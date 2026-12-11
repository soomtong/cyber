---
aliases: [VM 런타임, vm.c, 인터프리터 루프, dispatch, interrupt와 fuel]
tags:
  - study
  - cyber
  - vm
  - runtime
  - interpreter
  - dispatch
  - integer-overflow
  - resource-limits
---

# 05. VM 런타임: 태그 없는 슬롯 위의 token-threaded 인터프리터와 그 한도

> 기준: 저장소 커밋 `c2e4dbd0`(0.5.10). 소스 위치 `src/file:줄`은 모두 이 커밋 기준이다.
> 대상 소스: `src/vm.c`(인터프리터 루프, 2051줄), `src/vm.h`(C · Zig 공유 구조체와 opcode 표), `src/vm.zig`(VM, eval 진입, C가 부르는 Zig 헬퍼), `src/thread.zig`(스레드, 스택 성장 · 상한 · 포인터 보정, panic unwind), `src/heap.zig` · `src/heap_value.zig`(sweep), `src/debug.zig`(pc → 소스 위치), `src/value.zig`, `src/runtime.zig`, `src/mem_account.zig`, `src/string.zig`(SIMD 검색), `src/lib.zig`(C API).
> 선행: [04-bytecode-gen.md](04-bytecode-gen.md)(IR → 바이트코드, 레지스터 할당, 인라인). 힙 객체와 ownership은 [06](06-memory-ownership.md), generator · fiber 명령은 [07](07-coroutines-concurrency.md), 임베딩 API 전반은 [08](08-embedding-builtins-tests.md).
> 실행 환경: Apple M1 Max. macOS(aarch64) 바이너리와 Linux(aarch64, musl 정적, OrbStack VM 위 Docker `alpine`) 바이너리. 둘 다 `c2e4dbd0`의 ReleaseSafe 빌드이고 `--version`은 `0.5.10-DEV build-0-local`이다. 임베딩 실험은 같은 커밋의 `zig build lib -Doptimize=ReleaseSafe`(macOS, `-Dtarget=aarch64-linux-musl`)로 만든 `libcyber.a`에 작은 C 호스트를 링크했다.
> 표기: [실행]은 두 플랫폼에서 돌려 출력을 확인한 것, [판독]은 소스만 읽고 실행하지 않은 것, [문서]는 저장소 결정 문서 · 릴리스 노트의 서술을 옮긴 것이다. 예제 파일은 저장소 밖(스크래치 디렉터리 `ex/05/`)에 두었고 본문에 소스를 실었다.

## 1. 한줄 요약

Cyber의 VM은 u16 단위 가변 길이 명령을 opcode 바이트로 jump table을 색인해 실행하는 레지스터 기반 token-threaded 인터프리터(`execBytecode`, `src/vm.c:472`)이고, 값은 타입 태그가 없는 8바이트 슬롯 여러 개로 펼쳐지며(정적 타입이 해석을 정한다), 부호 있는 정수 산술은 빌드 모드와 무관하게 넘치면 'Integer overflow.' panic이고, 신뢰할 수 없는 스크립트를 멈추는 네 수단(interrupt, fuel, stack limit, memory limit)은 모두 "핫 루프에서는 분기 하나, 드문 일은 `RETURN(code)`로 루프를 빠져나가 Zig가 처리"라는 한 가지 원칙으로 들어가 있다.

## 2. 이 장이 다루는 설계 문제

### 2.1 정적 타입 언어의 인터프리터는 무엇이 다른가

동적 언어 VM(CPython, Lua, Wren)의 값은 스스로 타입을 안다. 명령은 다형적이다: Lua의 `OP_ADD`는 두 피연산자의 태그를 보고 정수 덧셈, 부동소수 덧셈, 메타메서드 호출 가운데 하나를 고른다. 그래서 값 표현은 "태그 + payload"이고(Lua의 `TValue`, CPython의 `PyObject*`, Wren의 NaN-boxed `Value`), 명령 하나의 비용에 태그 검사가 들어간다.

정적 타입 언어의 인터프리터는 이 축이 반대다. 타입은 컴파일 타임에 다 정해졌으므로 값에 태그를 실을 이유가 없고, 대신 명령이 타입별로 특수화된다(`Add`, `AddOvf ... bits`, `FADD`, `F32_ADD`, `CMP_STR`). 대가는 세 가지다.

1. 런타임이 "이 슬롯이 포인터인가"를 값에서 알 수 없다. 스택을 옮길 때 포인터를 고치는 일, panic 때 힙을 정리하는 일은 컴파일러가 만든 별도 표(`ptr_table` · `ptr_layouts`, 타입 ID)에 기대고, 그 표가 불완전하면 메모리가 깨진다(F-10, F-156 ~ F-159, 4.7절).
2. 값이 슬롯 하나보다 클 수 있다(`str`은 3슬롯, `?int`는 2슬롯). 호출 규약 · 이동 명령 · 반환 명령이 크기별로 늘어난다.
3. 좁은 정수(`i8` ~ `i32`)를 64비트 레지스터에 담을 때 위쪽 비트를 언제 정규화하는지가 규약이 된다. 이 규약을 어긴 명령은 조용히 틀린 값을 낸다(F-82, 4.6절).

### 2.2 정수 overflow의 기본 의미

C는 부호 있는 overflow를 UB로 두고, Rust는 debug에서 panic · release에서 wrap, Swift는 항상 trap, Zig는 safety-checked illegal behavior(Debug · ReleaseSafe에서 panic), Python은 임의 정밀도로 문제 자체를 없앤다. 인터프리터에서 이 선택의 비용 구조는 네이티브 컴파일러와 다르다. dispatch 비용이 명령마다 이미 크므로 overflow 검사의 상대 비용이 작다. Cyber 0.5.0은 이 논거 위에서 "항상 검사"를 골랐다(4.6절).

### 2.3 신뢰할 수 없는 스크립트를 멈추는 수단

Cyber의 주 용도 가운데 하나는 LLM 에이전트가 쓴 스크립트를 호스트 프로세스 안에서 돌리는 것이다(`docs/decisions/project_direction.md` "용도"). 무한 루프, 폭주 재귀, 폭주 할당, 오래 막히는 호스트 호출이 모두 호스트를 멈추거나 죽일 수 있다. 각 언어 런타임은 이 문제를 다르게 풀었다.

| 런타임 | 실행 중단 수단 | 검사 위치 | 비고 |
|---|---|---|---|
| Lua 5.x | `lua_sethook(L, f, LUA_MASKCOUNT, n)` | n개 명령마다 hook 호출 | 호스트가 hook 안에서 `luaL_error` 등으로 끊는다 |
| Erlang BEAM | reduction budget | 함수 호출 · BIF 등에서 차감, 바닥나면 스케줄러가 선점 | 선점용이지 종료용이 아니다 |
| JVM(HotSpot) | safepoint | 메서드 반환과 루프 back-edge의 poll(C2는 counted loop의 poll을 생략하거나 loop strip mining으로 바깥 루프에만 둔다) | 전통적으로 전역 polling page 하나의 읽기 trap. JEP 312(Thread-Local Handshakes, JDK 10)가 poll 주소를 스레드별로 두어 스레드 하나만 세울 수 있게 했다(poll에 스레드 구조체 로드가 하나 늘어난다) |
| Wasmtime | fuel, epoch interruption | 둘 다 컴파일된 코드에 심은 검사. fuel은 실행한 Wasm 명령 수의 결정적 계수, epoch는 호스트가 올리는 전역 카운터와 deadline의 비교 | 공식 문서: fuel은 "completely deterministic"이고 overhead가 더 크며, epoch는 "relatively low overhead"지만 wall-time 기반이라 "non-deterministic". 검사 위치(함수 진입 · 루프 머리)는 이 문서에 없고 원문으로 확인하지 못함 |
| CPython | `PyErr_SetInterrupt`(SIGINT 도착을 흉내), eval breaker | eval loop가 함수 진입(`RESUME`)과 역방향 점프(`JUMP_BACKWARD`)에서 eval breaker를 확인(버전별 정확한 배치는 원문으로 확인하지 못함) | 멈춤은 `KeyboardInterrupt` 예외라 스크립트가 잡을 수 있다. 종료 보장 수단이 아니다 |
| Cyber 0.5.10 | `cl_vm_interrupt`, `cl_vm_set_fuel`, `cl_vm_set_stack_limit`, `cl_vm_set_memory_limit` | 역방향 `JUMP`(오프셋 <= 0), `CALL` 계열, `FIBER_RESUME`. 스택 · 메모리는 성장 지점 | 멈춤은 panic과 같은 unwind, VM은 재사용 가능 |

### 2.4 같은 스크립트가 아키텍처마다 같은 값을 내는가

C로 쓴 인터프리터는 C의 UB를 그대로 물려받는다. `INT64_MIN / -1`은 x86_64 `idiv`에서 SIGFPE이고 arm64 `sdiv`에서는 조용히 감긴 값이며, 64 이상의 시프트, 범위 밖 float → int 변환도 C에서는 정의되지 않는다. Cyber는 0.4.2 이후 이 가운데 나눗셈(F-220)과 float → int(F-222)를 정의된 panic으로 바꿨고, x86_64 AVX2 빌드에서만 틀리던 SIMD 바이트 검색(F-160)을 고쳤다. 시프트 횟수는 아직 C의 UB 위에 있다(8절). (2026-12-11 고침: 폭 이상이면 `<<` · `>>`는 0, O-22)

## 3. 이론적 배경과 계보

### 3.1 dispatch: threaded code에서 computed goto까지

threaded code(J. R. Bell, "Threaded Code", CACM 16(6), 1973)는 원래 PDP-11에서 명령 목록을 서브루틴 주소의 배열로 두고 각 루틴이 다음 주소로 직접 뛰게 하는 구조를 가리켰다. 같은 시기 Forth 구현과 R. B. K. Dewar의 indirect threaded code(CACM 18(6), 1975)를 거치며 direct · indirect · token threading(명령 스트림에 주소 대신 표 색인을 두는 변형)이라는 분류가 굳었고, GCC의 labels-as-values 확장(`&&label`, `goto *p`, 이 장에서 computed goto라 부른다)이 C 인터프리터에서 그 구조를 쓸 수 있게 했다. M. A. Ertl과 D. Gregg("The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level Parallelism 5, 2003)는 효율적인 인터프리터가 실행 명령의 3.2 ~ 13%를 간접 분기로 쓰고 모의한 여러 구성에서 그 분기가 실행 시간의 절반 이상을 먹는다는 것, 그리고 BTB 계열 예측기에서는 핸들러마다 자기 간접 분기를 갖는 threaded dispatch가 `switch` 하나로 모이는 dispatch보다 예측 적중률이 높다는 것을 시뮬레이션과 측정으로 보였다. 이 결론은 2003년의 예측기에 대한 것이다. 간접 분기를 이력으로 예측하는 최근 프로세서(ITTAGE 계열)에서는 두 dispatch의 차이가 크게 줄었다는 후속 보고가 있으므로(Rohou · Swamy · Seznec, CGO 2015. 이 장에서 원문을 다시 확인하지는 못함), computed goto의 이득을 예측 적중률만으로 설명하면 과장이다.

Cyber는 그 가운데 token threading을 골랐다: 명령 스트림에는 opcode 바이트가 있고, 각 핸들러 끝의 `NEXT()`가 `goto *jumpTable[*(u8*)pc]`로 다음 핸들러를 표에서 찾는다(`src/vm.c:658`). 핸들러 주소를 명령 자체에 심는 direct threading은 아니다. 같은 자리에 있는 다른 구현을 메커니즘 수준에서 비교하면 이렇다.

| 구현 | 명령 모델 | dispatch | 값 표현 |
|---|---|---|---|
| Cyber 0.5.10 | 레지스터(3-주소), u16 가변 길이, 144 opcode | computed goto, opcode 바이트 → `jumpTable`(token threading) | 태그 없는 8바이트 슬롯, 다중 슬롯 값 |
| Lua 5.4 | 레지스터, 32비트 고정 폭 | `switch`, GCC 계열이면 `ljumptab.h`의 jump table(computed goto) | 태그 + 값(`TValue`) |
| LuaJIT 2 인터프리터 | 레지스터, 32비트 고정 폭 | DynASM으로 쓴 어셈블리, 핸들러마다 다음 명령을 디코드하고 dispatch 표로 뛴다 | NaN-tagging |
| CPython 3.x | 스택, 16비트 코드 단위 | computed goto(`USE_COMPUTED_GOTOS`), 3.14부터 빌드 옵션 `--with-tail-call-interp`(Clang 19 이상의 `musttail` · `preserve_none`)로 핸들러 간 tail call | 객체 포인터 |
| Wren | 스택 | computed goto(`WREN_COMPUTED_GOTO`) | NaN-tagging(`WREN_NAN_TAGGING`) |

CPython 3.14의 tail-calling interpreter는 What's New의 표현으로 "tail calls between small C functions that implement individual Python opcodes, rather than one large C `case` statement"이다. 핸들러가 작은 함수라 컴파일러가 거대한 함수 하나에서 레지스터 할당을 망치는 문제를 피한다. opt-in이고 Clang 19 이상 · x86-64와 AArch64에서만 동작하며, 문서가 적은 이득은 pyperformance 기하 평균 3 ~ 5%(기준은 Clang 19로 빌드한 3.14)이고 PGO와 함께 쓸 것을 권한다. Cyber의 `execBytecode`는 여전히 2000줄 가까운 함수 하나이고, `pc`와 `stack`을 지역 `register` 변수로 두어 컴파일러가 레지스터에 상주시키기를 기대한다(4.3절에서 어셈블리로 확인).

### 3.2 값 표현: tagging, NaN-boxing, unboxed slot

동적 타입 언어의 값 표현 기법은 D. Gudeman, "Representing Type Information in Dynamically Typed Languages"(University of Arizona TR 93-27, 1993)가 tagged word, partitioned word, object pointer, large wrapper, typed location으로 분류해 정리했다. NaN-boxing(IEEE 754 NaN의 payload에 포인터 · 태그를 싣는 표현)의 원형도 이 보고서에 있다: 2.6.1절 "Using IEEE NaN Codes"가 float가 아닌 값을 NaN 부호에 싣는 방법을 적는다. 다만 그 절이 다루는 것은 32비트 single 워드(다른 타입에 24비트가 남는다)이고, 64비트 double의 quiet NaN에 48비트 포인터를 싣는 오늘의 형태는 아니다. 그 형태를 누가 처음 구현했는지는 확인하지 못했다. 지금은 LuaJIT, JavaScriptCore, SpiderMonkey, Wren 등이 쓰고, Cyber 0.3도 썼다(`docs/history/ownership_memory.md`).

unboxed value는 ML · Haskell 구현 문헌(Peyton Jones & Launchbury, "Unboxed Values as First Class Citizens in a Non-Strict Functional Language", FPCA 1991)에서 "힙 박스 없이 기계 표현 그대로 다루는 값"을 가리켰다. Cyber 0.4 이후는 언어 전체가 정적 타입이 되면서 모든 값이 이 의미의 unboxed slot이 됐고, 태그는 값이 아니라 명령과 컴파일러의 표에 있다. 0.5.10에도 NaN-boxing 매크로와 주석이 죽은 채 남아 있다(4.4절).

### 3.3 정수 overflow: UB, trap, wrap, checked

C의 부호 있는 overflow는 UB이고, W. Dietz, P. Li, J. Regehr, V. Adve("Understanding Integer Overflow in C/C++", ICSE 2012)는 동적 검사 도구 IOC로 실제 코드를 조사해, 의도된 wraparound가 통념보다 흔하고(SPEC CINT2000에서 200곳 이상) 우발적 overflow도 많으며, 의도와 무관하게 정의된 것과 UB인 것이 섞여 있고, UB에 기대던 프로그램이 컴파일러 최적화의 개선으로 실제로 깨졌음을 보였다(SQLite, PostgreSQL, GCC, LLVM 등에서 UB overflow를 찾아 보고). Rust RFC 560(integer overflow)은 `+ - *`에 대해 debug assertion이 켜진 빌드에서 panic, 꺼진 빌드에서 two's complement wrap(UB가 아니라 정의된 결과)을 정했고 `INT_MIN / -1` · `INT_MIN % -1`은 빌드와 무관하게 panic으로 두었으며, Swift는 기본 trap에 `&+`를, Zig는 safety-checked illegal behavior에 `+%` · `+|` · `@addWithOverflow`를 두었다. Cyber 0.5.0은 Swift · Zig 쪽의 "항상 검사"를 고르되 연산자 대신 메서드(`wrapping_add`, `checked_add`)로 탈출구를 두었고, raw 정수(`r8` ~ `r64`)는 감기게 했다(`docs/decisions/project_int_overflow.md` 결정 1 ~ 4).

### 3.4 선점과 polling: safepoint, reduction, fuel

M. Feeley("Polling Efficiently on Stock Hardware", FPCA 1993)는 interrupt 검사를 코드에 배치하는 방법으로 "balanced polling"을 제안했다. 검사 사이 거리의 상한을 보장하면서, 모든 프로시저 진입 · 반환에 검사를 넣는 call-return polling보다 비용이 낮다는 것이다(초록의 수치로 call-return polling의 overhead가 보통 70%, 많게는 400% 넘게 더 크다). JVM의 safepoint poll, BEAM의 reduction 차감, Wasmtime의 fuel과 epoch가 같은 문제의 다른 답이다. Cyber는 Feeley의 분류로 보면 "루프 back-edge + 호출"에 검사를 두는 단순 배치이고, 한 검사점에서 `interrupt` 플래그 읽기와 `fuel` 감소를 한 조건식으로 합쳤다(`src/vm.c:393`). 단위도 다르다. Wasmtime의 fuel은 실행한 Wasm 명령 수에 대응하지만 Cyber의 fuel은 통과한 검사점 수다. 검사점 사이의 명령이 몇 개든 1만 줄어든다. 그래서 Cyber의 fuel은 일의 양이 아니라 back-edge와 호출의 횟수를 재고, 바이트코드 생성기의 결정(인라인)에 따라 같은 소스의 소비량이 달라진다(4.9절).

### 3.5 스택: segmented에서 contiguous로

Go는 1.3(2014-06)에서 goroutine 스택을 segmented 모델에서 contiguous 모델(넘치면 두 배 영역으로 복사하고 스택 안 포인터를 고침)로 바꿨고, 런타임을 Go로 옮긴 1.4(2014-12)에서 초기 스택을 8192바이트에서 2048바이트로 줄였다. 복사 방식은 계산이 segment 경계를 반복해 넘나드는 "hot split" 문제를 없애는 대신, 스택 안을 가리키는 포인터를 모두 찾아 고쳐야 한다는 조건을 단다. Go는 컴파일러가 만든 stack map으로 이것을 한다. Cyber도 같은 길이다: 성장형 연속 스택을 1.5배로 키우고, 바이트코드 생성기가 호출 지점마다 남긴 포인터 레이아웃(`ptr_table`)으로 고친다. 그 표의 누락이 F-10 · F-156 ~ F-159였다(4.7절).

### 3.6 panic: unwind도 abort도 아닌 sweep

Rust의 panic은 기본으로 unwind해서 각 프레임의 소멸자를 돌리고, `panic=abort`는 프로세스를 끝낸다. Go의 panic은 defer를 돌리며 unwind하고 `recover`로 잡을 수 있다. Cyber의 panic은 복구 대상이 아니라 eval 단위의 중단이고(복구 가능한 실패는 `!T`), 스택 프레임의 소멸자를 돌리지 않은 채 스레드 힙을 통째로 sweep한다(4.8절). 반대로 fiber 취소(cancel)는 cancel pad를 통해 소멸자를 돈다(07장). 이 비대칭이 설계 포인트다.

## 4. Cyber의 메커니즘

### 4.1 eval에서 `execBytecode`까지

```
cl_vm_eval (lib.zig)            CLI도 같은 길: main.zig → cl_vm_eval_path
  └ VM.eval (src/vm.zig:749)
      ├ compiler.compile(...)                    01 ~ 04장. 0.5.10부터 core · std 본문은 닿을 때만 sema · 생성
      └ VM.exec_bytecode (src/vm.zig:857)
          ├ prepEval (src/vm.zig:842)            pc = main 시작, main 프레임 크기만큼 스택 확보
          ├ main_thread.resetStop()              interrupt 지움, fuel = fuel_limit 또는 INT64_MAX (src/thread.zig:913)
          └ Thread.exec_auto (src/thread.zig:924)
                while (true) {
                    res = execBytecode(t)                   src/vm.c:472
                    RES_SUCCESS        → break
                    RES_AWAIT          → error.Await        호스트 future 대기, CL_AWAIT로 eval 밖으로
                    RES_STACK_OVERFLOW → growStackAuto(); continue    확장 요청이지 오류가 아니다
                    RES_INTERRUPT      → handleStop           'Interrupted.' 또는 'Out of fuel.'
                    RES_PANIC/UNKNOWN  → handleExecResult → handleInterrupt → thread.panic
                }
      (panic · 중단으로 끝나면 VM.eval이 main 스택을 처음 크기 511슬롯으로 줄인다: src/vm.zig:709)
```

`ResultCode`(`src/vm.h:944`)는 0.4.2와 같은 여섯 개다(`RES_SUCCESS`, `RES_AWAIT`, `RES_PANIC`, `RES_STACK_OVERFLOW`, `RES_UNKNOWN`, `RES_INTERRUPT`). 달라진 것은 의미다. `RES_AWAIT`는 0.4.8부터 호스트 future를 기다리며 eval을 중단(`CL_AWAIT`)하는 실제 경로가 됐고, `RES_UNKNOWN`으로 새던 인터프리터 할당 실패는 0.4.5부터 `allocFailed`를 거쳐 'OutOfMemory' panic이 된다(`docs/decisions/project_memory_limit.md` 결정 2). [판독]

핵심 구조는 0.4.2와 같다. `execBytecode`는 프로그램이 끝나거나 Zig가 처리할 일이 생길 때까지 도는 함수이고, 드문 일(스택 확장, panic, 중단, 대기)은 `RETURN(code)`로 루프를 떠나 `exec_auto`가 처리한 뒤 같은 `pc`/`fp`로 다시 들어간다. `exec_auto`의 주석이 이유를 적는다: "To reduce the amount of code inlined in the hot loop, handle StackOverflow at the top and resume execution."(`src/thread.zig:922`)

### 4.2 Zig와 C의 경계: padding과 comptime 검사

인터프리터 루프는 C이고 나머지 런타임은 Zig다. C가 읽는 `Thread`(pc, fp, stack_end, fuel, interrupt …)는 Zig `Thread` 구조체 안의 `c: ThreadC`(extern struct) 필드다. 바깥 Zig 구조체는 필드 순서가 자유이고 C가 모르는 타입(`std.mem.Allocator`, `std.ArrayList`)을 담으므로, C 쪽은 앞부분을 padding으로 건너뛴다.

```c
// src/vm.h:918
typedef struct ZThread {
#if !defined(__wasm__)
    u8 padding[16];
#endif
    Thread c;
    ZHeap heap;
} ZThread;
```

`ZHeap`(`src/vm.h:849`)과 `ZVM`(`src/vm.h:928`)의 padding은 빌드 모드마다 다르다. runtime safety가 켜지면 모든 `std.ArrayList` · `std.HashMapUnmanaged`가 pointer-stability lock(`usize`)을 갖고 Zig가 필드를 재배치하기 때문이다(`ZHeap` 120/96바이트, `ZVM` 104/88바이트, wasm은 16). 오프셋은 세 곳의 `comptime` 블록이 검사하고 어긋나면 양쪽 오프셋을 찍는 컴파일 오류가 된다(`src/thread.zig:363`, `src/heap.zig:1858`, `src/vm.zig:1016`). 이 검사는 바깥 구조체 안의 `c` 위치만 본다. `ThreadC`와 C `Thread`의 필드별 오프셋은 lib 테스트 "thread internals."가 비교한다. 0.4.2 이후 `Thread`에 `stack_limit`(0.4.4), `host_alloc_failed`(0.4.23), `cur_fiber` · `fibers` · `host_depth`(0.4.7 이후, fiber)가 들어왔는데, 모두 `c` 안이라 padding은 바뀌지 않았다. [판독]

비용 측면에서 이 경계는 어셈블리까지 이어진다. 4.9절의 `JUMP` 핸들러는 `t` 기준 오프셋 128(`fuel`)과 144(`interrupt`)를 읽는데, 이것은 16바이트 padding + `Thread` 안의 오프셋이다.

### 4.3 dispatch 루프

```c
// src/vm.c:656
STATIC_ASSERT(sizeof(jumpTable) == (CodeEND + 1) * sizeof(void*), JUMP_TABLE_INCOMPLETE);
#define CASE(op) Code_##op
#define NEXT() \
    do { \
        PRE_TRACE(); \
        goto *jumpTable[*(u8*)pc]; \
    } while (false)
...
// src/vm.c:673
register Inst* pc;
register Value* stack;
pc = t->c.pc;
stack = t->c.fp;
```

- `Inst`는 `uint16_t`, `Value`는 `uint64_t`다(`src/vm.h:361`, `362`). 명령의 첫 u16 하위 바이트가 opcode이고 피연산자는 모두 u16 단위로 이어진다. 64비트 즉시값은 `READ_U64`가 4단위를 조립하고(`src/vm.c:475`), 함수 주소는 48비트(`READ_U48`)로 명령에 직접 박힌다. 사용자 공간 주소가 48비트에 든다는 가정이다.
- opcode는 144개다(`CodeEND` 포함. 0.4.2는 132). 새로 생긴 것은 overflow 검사(`AddOvf` · `SubOvf` · `MulOvf` · `AddI16Ovf` · `NegOvf`, 0.5.0), `ASR`(0.4.5), fiber(`FIBER_RESUME` · `SUSPEND` · `FIBER_END`, 0.4.7), `CHK_ERR_SET`(0.5.7), `and_64` 등이다. `jumpTable`의 주석 처리되지 않은 `JENTRY` 144개와 enum `Code*` 144개가 같은 순서임을 스크립트로 확인했다. `STATIC_ASSERT`는 개수만 보고 순서는 보지 않는다. [판독]
- `-DCGOTO=1`은 `build.zig:660`이 항상 넘긴다. `switch` 대체 경로는 여전히 컴파일되지 않는다: `-DCGOTO=0`으로 문법 검사하면 `src/vm.c:690: error: expected ';' after goto statement`(`NEXT()`의 `goto beginSwitch` 뒤 세미콜론 누락, `src/vm.c:669`). computed goto를 지원하지 않는 컴파일러(MSVC)로는 빌드할 수 없다는 뜻이다. [실행: `zig cc -fsyntax-only`]

`-O2 -DCGOTO=1`로 `vm.c`를 어셈블리로 뽑아 보면(aarch64, `zig cc -S`) `execBytecode` 안의 간접 분기 `br xN`이 152개다. jump table 항목(144)과 거의 같은 수이고, 핸들러마다 자기 dispatch를 가진다는 뜻이다. x86_64(`-target x86_64-linux-gnu`)에서는 `jmpq *`이 141개로, 컴파일러가 일부 꼬리를 합쳤다. Ertl & Gregg가 말한 "핸들러별 간접 분기"가 실제로 유지되는지는 이런 식으로 빌드마다 확인해야 한다. 컴파일러가 tail merge로 dispatch를 한 점에 모으면 computed goto의 이점이 사라진다. [실행: 어셈블리 생성]

산술 핸들러는 매크로가 찍는다(`INTEGER_BINOP` `src/vm.c:420`, `UINT_BINOP` `:429`, `INT_OVF_BINOP` `:341`). 누산기(accumulator) 없는 3-주소 형태이고, 이것이 V8 Ignition(레지스터 + 누산기)과의 구조적 차이다. 문맥(`pc`, `fp`)을 Thread에 되써 주는 곳은 `RETURN(code)`(`src/vm.c:384`), `CALL_HOST`, `AWAIT`, fiber 전환(`FIBER_SWITCH_OUT`, `src/vm.c:370`)뿐이다. 나머지 명령은 상태를 메모리에 쓰지 않는다. 그래서 Zig 헬퍼(`zAllocClosure` 등) 안에서 `t->c.pc`는 낡은 값일 수 있고, trace 빌드만 `PRE_TRACE()`로 매 명령 `trace_pc`를 저장한다.

### 4.4 값 표현과 NaN-boxing 잔재

0.4 이후 값은 태그 없는 8바이트 슬롯이고, 큰 값은 여러 슬롯에 펼친다. `str`은 `{buf, ptr, len}` 3슬롯(`buf == NULL`이면 정적 문자열), `?int`는 `{tag, value}` 2슬롯, trait 값은 `{vtable 번호, impl 포인터}` 2슬롯이다. 이동 명령이 `MOV`, `MOV_2/3/4`, `MOV_N`으로 크기별로 있고, 반환 명령도 `RET_0`, `RET`, `RET_N`으로 나뉜다.

0.4.2 장이 꼽은 NaN-boxing 잔재는 0.5.10에도 그대로다. [판독]

- `src/vm.h:31` ~ `136`의 `SIGN_BIT`, `TAGGED_VALUE_MASK`, `BOOLEAN_MASK`, `ERROR_MASK`, `VALUE_BOX_PTR`, `VALUE_INTERRUPT`, `VALUE_IS_FLOAT`, `VALUE_IS_BOOLEAN` 등. `vm.h` 밖에서 이 이름을 쓰는 곳을 `rg`로 찾으면 0건이다. `VALUE_IS_CLOSURE`(`src/vm.h:131`)는 없는 필드 `vm->c.typesPtr`를 참조해 쓰면 컴파일되지 않는다.
- `src/value.zig:40`의 doc comment는 아직 "NaN tagging over a f64 value."라고 `Value`를 설명한다. `Value`는 실제로 `extern union { val: u64, ptr, ... }`(`src/value.zig:45`)일 뿐이다. 같은 파일의 `bothFloats` · `getPrimitiveTypeId` · `isFloatOrPointer`는 정의되지 않은 메서드 `isFloat`를 부른다. Zig의 lazy analysis 때문에 아무도 부르지 않는 함수는 분석되지 않아 빌드가 깨지지 않는다(lib-test의 `refAllDeclsRecursive`도 메서드 본문까지는 분석하지 않는 것으로 보인다. 확인하지 못함). `src/runtime.zig:263`의 `prepThrowError`도 VM에 없는 `c.c.curFiber`를 참조한다.

정적 타입이라 태그를 지운 결정 자체는 0.4 초(2024-07 `Slot` 커밋, `docs/history/ownership_memory.md`)에 끝났다. 남은 것은 청소이고, 8.1절의 발견 목록(D-2)에 올렸다.

### 4.5 프레임과 호출 규약

프레임 한 개는 이 순서의 슬롯이다(슬롯 번호 = 덤프의 `%N`).

```
 %0 .. %(r-1)    반환 슬롯 r개(ret_size). str이면 3, void면 0
 %r              callinfo (call_inst_off, 프레임 종류 vm/host/init/gen)
 %r+1            반환 주소(호출자의 다음 pc)
 %r+2            이전 fp
 %r+3            callee 슬롯(클로저 · trait 객체 · 함수 값)      CALLEE_START 3   (src/vm.h:148)
 %r+4 ..         인자                                           CALL_ARG_START 4 (src/vm.h:145)
 ..  frame-1     지역 · 임시
```

[실행] `a1_call.cy`의 덤프(macOS · Linux 같음, 주소만 다름).

```
fn sum(n int) -> int:
    if n == 0:
        return 0
    return n + sum(n - 1)
print(sum(3))
```

```
--0 `fn sum`
0:216 .chk_stk: ret=1, frame=15
0:219 .const_16s: %7 = 0
0:222 .cmp: %6 = (%5 == %7)
0:226 .jump_f: if (!%6) jmp @233
0:229 .const_16s: %0 = 0
0:232 .ret:
0:233 .const_16s: %8 = 1
0:236 .sub_ovf: %7 = %5 - %8 i64
0:241 .const_16s: %9 = 0
0:244 .cmp: %8 = (%7 == %9)
0:248 .jump_f: if (!%8) jmp @256
0:251 .const_16s: %6 = 0
0:254 .jump: jmp @274
0:256 .const_16s: %14 = 1
0:259 .sub_ovf: %13 = %7 - %14 i64
0:264 .call: %8 = a1_call.sum(%13..%14) 0
0:269 .add_ovf: %6 = %7 + %8 i64
0:274 .add_ovf: %0 = %5 + %6 i64
0:279 .ret:
```

세 가지를 읽는다. (1) 04장의 인라이너가 재귀를 한 단계 펼쳤다(`n - 1`과 `== 0` 비교가 두 번). 그래서 실제 `call`은 두 단계에 한 번이다. (2) `call: %8 = sum(%13..%14)`의 base는 9다: 결과 목적지는 `base - ret_size = 8`, 인자는 `base + 4 = 13`. 호출자가 인자를 callee가 기대하는 자리에 미리 만들어 두므로 인자 복사가 없다. (3) `-`와 `+`가 0.4.2의 `sub` · `add`가 아니라 `sub_ovf` · `add_ovf ... i64`다(4.6절).

호출은 세 명령이 나눠 한다. [판독]

```c
// src/vm.c:996  CALL
CHECKPOINT();
u16 base = pc[1];
uintptr_t ret_fp = (uintptr_t)stack;
stack += base;
stack[0] = VALUE_CALLINFO(false, CALL_INST_LEN, 0);
stack[1] = (uintptr_t)(pc + CALL_INST_LEN);
stack[2] = ret_fp;
pc = (Inst*)READ_U48(2);

// src/vm.c:981  CHK_STK (callee의 첫 명령)
stack -= ret_size;                       // fp를 반환 슬롯 앞으로. 스택 워커가 fp + ret_size로 callinfo를 찾는다
if (stack + frame_size >= t->c.stack_end) RETURN(RES_STACK_OVERFLOW);

// src/vm.c:1074  RET (ret_size == 1)
pc = (Inst*)stack[2];
stack = (Value*)stack[3];
```

호출자 프레임과 callee 프레임이 겹친다: 호출자의 `%8`이 callee의 `%0`(반환 슬롯)이고 호출자의 `%13`이 callee의 `%5`(인자)다. `RET`은 반환값을 복사하지도 슬롯을 정리하지도 않는다. `CHK_STK`가 반환 슬롯을 0으로 초기화하지 않는 이유는 주석이 적는다: "Don't zero the ret memory since the parameters may depend on it. e.g. a = foo(&a)"(`src/vm.c:986`). `CALL`이 callee의 `CHK_STK`보다 먼저 `stack[0..2]`를 쓰는 것이 안전한 이유는 그 세 슬롯이 호출자 프레임 안(호출자가 `reg_end += 4`로 잡아 둔 자리, `src/bc_gen.zig:2884`)이기 때문이다.

`CALL_HOST`(`src/vm.c:1008`)는 같은 레이아웃에 host callinfo를 쓰고 Zig 함수(`HostFn = uint8_t (*)(ZThread*)`, `src/vm.h:985`)를 부른다. 인자 · 반환은 C 인자가 아니라 스택 슬롯이고, `t->c.pc = NULL`이 "호스트 프레임"의 표시다. 0.4.2 이후 이 핸들러가 커졌다: 값 생성 C API의 할당 실패(`host_alloc_failed` → `zHostCallResult`), 호스트가 eval을 멈추는 `RET_AWAIT`, fiber를 멈추는 `RET_FIBER_AWAIT`(`FIBER_SWITCH_OUT`)가 들어왔다. `CALL_HOST`에는 `CHECKPOINT()`가 없다. 호스트 함수 안에서 막힌 실행은 VM이 끊지 못하고 호스트 함수가 스스로 `cl_thread_interrupted(t)`를 봐야 한다(4.9절).

0.4.2 장의 결함 FN_HOST(F-11)는 고쳐졌다: `stack[pc[1]] = addr | ((u64)1 << 63)`(`src/vm.c:1978`, 2026-11-06 `dfaab96a`). [실행] `c3_fnhost.cy`(`use math` · `g := math.sqrt` · `print(g(16.0))`)는 두 플랫폼에서 `4.0`이다.

### 4.6 정수 산술과 overflow

0.5.0(2026-11-26 `b38209a3`)부터 부호 있는 정수(`int` = `i64`, `i32`, `i16`, `i8`)의 `+ - * **`, 단항 `-`, `/`는 결과가 타입에 들어가지 않으면 'Integer overflow.' panic이다. 빌드 모드와 무관하다(VM은 한 가지다). [문서: `project_int_overflow.md`]

```c
// src/vm.c:302
static inline i64 sextBits(u64 v, u16 bits) {
    u8 ext = 64 - bits;
    return (i64)(v << ext) >> ext;
}
// src/vm.c:308
static inline bool fitsBits(i64 v, u16 bits) {
    if (bits >= 64) return true;
    i64 lim = (i64)1 << (bits - 1);
    return v >= -lim && v < lim;
}
// src/vm.c:341  AddOvf · SubOvf · MulOvf의 몸체
#define INT_OVF_BINOP(builtin) \
    u16 dst = pc[1]; \
    u16 bits = pc[4]; \
    i64 left = sextBits(stack[pc[2]], bits); \
    i64 right = sextBits(stack[pc[3]], bits); \
    i64 res; \
    if (builtin(left, right, &res) || !fitsBits(res, bits)) { \
        panicIntOverflow(t); \
        RETURN(RES_PANIC); \
    } \
    ...
```

설계의 요점은 bits 피연산자다. 좁은 정수의 레지스터 위쪽 비트는 정의되지 않는 것이 VM의 규약이므로(`VALUE_AS_UINTEGER`의 주석 "Padding bits returned are undefined", `src/vm.h:119`), 검사 명령은 먼저 자기 폭으로 부호 확장하고 64비트 `__builtin_*_overflow`와 폭 검사(`fitsBits`)를 둘 다 한다. 같은 규약을 어긴 0.4.x의 `IDIV` · `IMOD` · `LSR`이 F-82(`i8(-8) / i8(2)`가 `124`)였고, 0.4.5에서 `bc_gen`의 `gen_width_binop`(`src/bc_gen.zig:2641`)이 연산 앞에 `sext` · `zext`를 넣는 식으로 고쳤다. 0.5.0의 검사 명령은 확장을 명령 안으로 넣은 것이다.

나머지 정수 명령의 의미(0.5.10). [판독, 아래 실험으로 실행 확인]

| 연산 | 핸들러 | 의미 |
|---|---|---|
| `int` `+ - *` | `AddOvf` · `SubOvf` · `MulOvf` `src/vm.c:1858` ~ `1866`, 상수 덧셈은 `AddI16Ovf` | 넘치면 panic |
| 단항 `-` | `NegOvf` `src/vm.c:1880` | `-int.min`은 panic |
| `/` | `IDIV` `src/vm.c:1795`, bits 피연산자 | 0이면 'Division by zero.', `right == -1`이면 `-left`가 폭에 드는지 검사. C의 `INT64_MIN / -1`을 피한다(F-220) |
| `%` | `IMOD` `src/vm.c:1836` | `right == -1`이면 언제나 0(Rust는 `MIN % -1`만 panic이고 그 밖의 `x % -1`은 0, Zig `@rem`은 0) |
| `**` | `Pow`, `ipow` `src/vm.c:274` | 곱마다 `__builtin_mul_overflow` |
| raw `r8` ~ `r64`의 `+ - *` | `Add` · `Sub` · `MUL`(u64) | 감긴다 |
| `<<`, `>>` | `LSL` · `LSR` `src/vm.c:1741`, `1746` | 횟수는 `right & 0xff`. `>>`는 부호 있는 정수에도 논리 시프트. 산술 시프트는 메서드 `asr`(`ASR` `src/vm.c:1751`, 0.4.5) |
| `int(float)` | `F2I` `src/vm.c:1908` | NaN · `[-2^63, 2^63)` 밖은 'The float is NaN or out of the range of `int`.' panic(F-222) |

비용은 이렇다. `s += 1` 한 문장이 4단위(`add_i16`)에서 5단위(`add_i16_ovf`)가 됐다(`project_int_overflow.md` "구현"). 어셈블리로 보면 aarch64 `AddOvf` 핸들러는 피연산자 로드 뒤 `lsl` · `asr` 쌍 두 번(부호 확장), `adds` + `b.vc`(64비트 넘침), `fitsBits`의 비교 두 번이 더해진다. 0.4.2의 `Add` 핸들러가 로드 둘 · `add` · 저장 · dispatch였던 것에 비해 십여 명령이 는다. 그래도 본문 시간은 0.4.3 → 0.5.10에서 그대로다(`project_startup_compile_cost.md`의 본문 시간 표: fib 19.3 → 20.4 ms, for 27.0 → 27.8 ms, M1 Max). dispatch와 메모리 접근이 지배적인 인터프리터에서 검사 비용이 상대적으로 작다는 3.3절의 논거가 측정으로 뒷받침되는 셈이다. 다만 fib의 0.4.3 → 0.5.0 사이 +1.2 ms(약 6%)가 검사 명령 때문인지는 가르지 않았다. [문서]

컴파일 타임 평가(`cte`)도 같은 결과를 낸다: 넘치는 상수 식은 'Integer overflow.' 컴파일 오류다(실험 E4). 그런데 매뉴얼 `docs/docs.md:6357`은 아직 "an integer wraps at its width"라고 적는다. 0.5.0 이전 서술이 남은 문서 불일치다(발견 D-1).

### 4.7 스택: 성장, 상한, 포인터 보정

스레드 스택은 `Value[]` 하나이고 511슬롯(약 4 KB, `InitStackLen`, `src/thread.zig:39`)에서 시작한다. `CHK_STK`(또는 generator 재개 `GEN_NEXT` · `GEN_END`)가 `RES_STACK_OVERFLOW`를 내면 `growStackAuto`(`src/thread.zig:1368`)가 1.5배(최소 16슬롯)로 키운다. fiber는 자기 스택을 64슬롯(512 B, `InitFiberStackLen`, `src/thread.zig:41`)에서 시작해 같은 규칙으로 키운다.

상한(0.4.4, `f03cf24c`, F-40). [문서: `project_stack_limit.md`]

```zig
// src/thread.zig:1368
pub fn growStackAuto(self: *Thread, handle_panic: bool) !void {
    @branchHint(.cold);
    if (self.c.stack_len >= self.c.stack_limit) {
        ... "Stack overflow. The stack limit is {} bytes." ...
        return self.stack_panic(handle_panic, msg);
    }
    var growSize = self.c.stack_len / 2;
    ...
    if (newCap > self.c.stack_limit) newCap = self.c.stack_limit;
    if (cy.MemAccount.of(self.alloc)) |acct| {
        if (!acct.fits((newCap - self.c.stack_len) * @sizeOf(Value))) return self.stack_panic(handle_panic, "OutOfMemory");
    }
    ...
```

- 기본 상한은 16 Mi 슬롯 = 128 MiB(`default_stack_limit`, `src/thread.zig:387`), 호스트는 `cl_vm_set_stack_limit`(`src/lib.zig:499`)로 바꾼다. 상한 검사는 `growStackAuto` 한 곳이고, 그 성장 경로는 cold로 표시되어 핫 루프에는 `CHK_STK`의 비교 하나만 남는다.
- `CHK_STK`에서 멈추면 callee 프레임에는 아직 debug sym이 있는 명령이 없다(`chk_stk`는 optional debug sym). `stack_panic`(`src/thread.zig:1402`)은 그래서 pc · fp를 호출 지점으로 옮긴 뒤 unwind한다. 트레이스 맨 위가 재귀 호출 줄인 이유다(실험 E5).
- 수백만 프레임의 트레이스는 양 끝 `trace_edge_frames`(20) compact frame만 남기고 `... N frames omitted ...` 한 줄로 줄인다(`allocStackTraceCapped`, `src/debug.zig:662`). 실험 E5에서 양 끝이 40줄씩 찍히는 것은 인라인된 재귀 한 단계가 compact frame 하나당 두 줄(인라인 지점 + 호출자)을 만들기 때문이다.

이동 시 포인터 보정은 `growStackPrecise`(`src/thread.zig:1449`)가 한다. 제자리 `resize`가 실패해 새 블록으로 복사하면, 프레임을 거슬러 올라가며 각 프레임의 호출 지점 pc로 `ptr_table`에서 포인터 레이아웃(`PtrSlot` 비트집합)을 찾아 `patch_frame_ptrs`(`src/thread.zig:162`)로 옛 범위의 주소를 새 범위로 옮긴다. 레이아웃은 `bc_gen`의 `push_site_ptr_layout`(`src/bc_gen.zig:4179`)이 호출 지점마다 기록한다. 0.4.2 이후 이 표의 구멍이 다섯 번 드러났다. [문서: `project_stack_ptr_patch.md`, `docs/releases/0.4.13.md`]

| 발견 | 구멍 | 수정 |
|---|---|---|
| F-10 | 걷기 루프가 main(`.init`) 프레임에서 패치 없이 끝났고, `call_ptr` · `call_union` · `call_trait` 지점은 레이아웃을 남기지 않았다 | 2026-11-08 `c94f1569` |
| F-156 | wasm32: 8바이트 칸에 4바이트 포인터 둘이 들어가는데 위 절반을 놓치고, 아래 절반 보정이 칸 전체를 덮었다 | 0.4.13, `PtrSlot.ptr_hi` |
| F-157 | choice의 앞 case가 첫 payload 칸을 표시하면 뒤 case의 벡터는 첫 원소만 보정 | 0.4.13 |
| F-158 | 취소된 fiber의 cancel pad가 부른 `@deinit`이 스택을 옮기면 아래 프레임의 borrow가 옛 스택을 가리킴(pad 시작 pc가 `ptr_table`에 없었음) | 0.4.13, `gen_cancel_pads`가 pad 시작에 레이아웃 기록 |
| F-159 | wasm32: 칸의 두 절반이 서로 다른 case에서 포인터일 때 조건을 칸 단위로 합침 | 0.4.13, `PtrSlot.split` |

fiber 스택이 들어오면서 보정 대상도 늘었다. 멈춘 fiber는 자기를 시작한 스택의 borrow를 가질 수 있으므로(`scope` 블록), 그 스택이 옮겨지면 멈춘 모든 fiber의 프레임도 걷는다(`patchFiberPtrs`, `src/thread.zig:1425`).

이 구조의 근본 약점은 "포인터가 어디 있는지를 런타임이 모른다"는 2.1절의 대가 그대로다. Go는 같은 문제를 GC용 stack map과 공유해서 GC 테스트가 함께 지켜 주지만, Cyber의 `ptr_table`은 스택 이동 한 곳에서만 쓰이고(`get_ptr_layout`의 호출처는 `growStackPrecise`와 `patchFiberPtrs`) 이동이 제자리 확장으로 끝나면 구멍이 드러나지도 않는다. 결정 문서가 남긴 열린 위험은 C 콜백으로 VM에 다시 들어간 뒤의 이동이다(`CALL_HOST` · `callFunc2`의 pc가 `ptr_table`에 없음). [실행] 실험 E8은 함수 포인터 호출(`call_ptr`) 아래 20만 단계 재귀로 스택을 옮긴 뒤 main의 `&x`와 인자로 넘긴 `&x`가 모두 맞는 값을 읽음을 보인다.

### 4.8 panic, unwind, sweep

panic은 두 곳에서 시작한다. VM 명령은 `panicStaticMsg`(`src/vm.c:314`)로 메시지 포인터와 길이를 `panic_payload` 한 칸(하위 48비트 포인터, 상위 16비트 길이)에 싣고 `RETURN(RES_PANIC)`. 호스트 함수는 `t.ret_panic(msg)`(`src/thread.zig:1306`)로 메시지를 복사하고 0이 아닌 값을 돌려준다. 그 뒤는 같다.

```
exec_auto → handleExecResult (src/thread.zig:870) → handleInterrupt (:881)
  ├ main thread면 VM.stopSpawnedThreads()      플래그 2를 세우고 worker 풀이 빌 때까지 대기 (src/vm.zig:565)
  ├ unwinding이면 std.debug.panic("Panic during unwinding. TODO: Abort.")
  └ thread.panic (src/thread.zig:45)
       ├ recordPanicTrace → allocContextTrace   unwindStack + allocStackTraceCapped. fiber면 resume 지점으로 이어 걷는다
       ├ exitFibers                               root 스택으로 돌아간다
       ├ freeHeapPages (src/thread.zig:309)        힙의 모든 살아 있는 객체를 destroyObject(obj, fatal=true)
       ├ main이면 VM.runCleanups()                 cl_vm_add_cleanup으로 등록한 호스트 정리
       └ heap.releaseFreePages()                   한도까지 자란 힙을 돌려준다
```

`thread.panic`의 첫 주석은 0.4.2와 같이 "TODO: Run stack error destructors."다(`src/thread.zig:50`). 정확한 규칙은 이렇다. [판독]

1. 스택 프레임의 지역 변수에 대해서는 아무것도 돌지 않는다. `unwindStack`(`src/thread.zig:1578`)은 트레이스용 `(pc, fp)`만 모은다.
2. `freeHeapPages`는 힙 페이지를 순서대로 훑으며 `destroyObject(obj, true)`를 부른다. `fatal = true`이면 `destroyObject`(`src/heap_value.zig:663`)는 자식 값의 소멸(`destructValueAt`)을 건너뛰고 메모리만 돌려준다. 객체 사이의 의존을 무시하고 한 번씩 해제하므로 이중 해제가 없다. 사용자 정의 `@deinit`은 바이트코드라 이 경로에서 돌지 않는다. 주석이 이 설계를 요약한다: "Sweep frees each heap object disregarding any dependencies. Triggered from fatal error."(`src/thread.zig:307`)
3. 그래서 파일 디스크립터, 띄운 프로세스 같은 호스트 자원은 panic 뒤 새어 나간다. 0.4.21의 `cl_vm_add_cleanup`(`src/lib.zig:105`)은 "panic · 중단으로 쓸려 나간 값의 호스트 자원"을 정리하는 콜백을 VM에 걸게 하고, `thread.panic`이 sweep 뒤 `runCleanups`(`src/vm.zig:554`)로 부른다. 즉 Cyber의 panic은 Rust의 unwind(소멸자 실행)와 abort 사이에서 "스크립트 소멸자는 돌리지 않되 호스트가 명시적으로 등록한 정리만 돈다"는 중간 지점에 있다.
4. 반대로 fiber 취소는 cancel pad를 거쳐 각 프레임의 소멸자를 돈다(07장). 정상 경로의 정리와 panic 경로의 정리가 다른 규칙이라, 소멸자의 부수 효과(로그, 원격 해제)에 기대는 코드는 panic 때 그 효과를 잃는다.

trace는 compact frame(`pc`, `fpOffset`)을 모았다가 `compactToStackFrame`(`src/debug.zig:565`)이 소스 위치로 바꾼다. pc → debug sym 조회는 여전히 선형 탐색이다("TODO: Binary search.", `src/debug.zig:97`). 비용은 panic 경로에만 들고, 0.4.4의 trace 상한(40)으로 출력 길이도 묶였다. 인라인된 callee의 pc는 `getInlineSite`(`src/debug.zig:725`)가 호출자 줄을 덧붙인다(실험 E6). 0.4.2 장의 두 결함은 고쳐졌다: generator 안의 panic이 unwind를 죽이던 F-03(2026-11-04 `c8d85d6f`, 실험 E9)과 `meta.stack_trace()`가 바깥 프레임 둘을 지우던 F-31(`0ea223d9`, 실험 E10).

### 4.9 interrupt와 fuel

```c
// src/vm.c:393
#define CHECKPOINT() \
    do { \
        if (UNLIKELY(*(volatile u8*)t->c.interrupt || --t->c.fuel < 0)) { \
            RETURN(RES_INTERRUPT); \
        } \
    } while (false)
```

검사점은 역방향 `JUMP`(오프셋 <= 0, `src/vm.c:935`), `CALL` · `CALL_TRAIT` · `CALL_PTR` · `CALL_UNION`, `FIBER_RESUME`(`src/vm.c:1569`)이다. `CALL` 안에서는 `stack += base` 이전에 검사하므로 `RETURN`이 저장하는 `(pc, fp)`가 호출자 프레임의 일관된 상태다. `CHK_STK`에 두지 않은 이유는 프레임 전환 도중(`stack -= ret_size`)이기 때문이다(`project_vm_interrupt.md` "구현 메모"). [판독]

- `t->c.interrupt`는 `u8*`이고 모든 스레드가 main 스레드의 `interrupt_flag`를 가리킨다(`src/thread.zig:522`, spawn 스레드는 `new_thread`에서 main의 포인터를 받는다). `cl_vm_interrupt`(`src/lib.zig:457`)는 `@atomicStore(..., 1, .release)` 한 번과 `notifyProgressFromSignal()`로 잠든 대기자를 깨운다. 값 2는 "main이 panic으로 멈추는 중"이고 spawn 스레드를 세우는 데 쓴다.
- `fuel`은 스레드별 `i64`이고 eval 시작마다 `fuel_limit > 0 ? fuel_limit : INT64_MAX`로 채운다(`src/thread.zig:918`). 무제한도 같은 감소 분기를 지나므로 분기 수가 늘지 않는다. `--fuel < 0`이므로 fuel N은 검사점 N개를 통과시키고 N+1번째에서 멈춘다(F-42, 0.4.4에서 이 의미로 문서 확정).
- `handleStop`(`src/thread.zig:898`)은 플래그가 1이면 'Interrupted.', 아니면 'Out of fuel.'을 panic 메시지로 넣고 panic과 같은 unwind를 한 뒤 `error.Interrupted`(`CL_ERROR_INTERRUPT`)를 돌려준다.

비용을 어셈블리로 보면(aarch64, `-O2 -DCGOTO=1`) `JUMP` 핸들러에 붙는 것은 이것뿐이다. [실행: 어셈블리 생성]

```
ldrsh  x8, [x21, #2]        ; offset = (int16_t)pc[1]
cmp    x8, #0
b.gt   LBB1_22              ; 앞으로 뛰면 검사점을 건너뜀
ldr    x9, [x19, #144]      ; t->c.interrupt (포인터)
ldrb   w9, [x9]             ; *interrupt (volatile)
cbnz   w9, LBB1_172         ; RES_INTERRUPT 경로
ldr    x9, [x19, #128]      ; t->c.fuel
subs   x9, x9, #1
str    x9, [x19, #128]
b.lt   LBB1_172
LBB1_22: add x25, x21, x8, lsl #1 ...   ; pc += offset, 다음 dispatch
```

뒤로 뛸 때만 로드 셋 · 저장 하나 · 분기 둘이 붙는다. 결정 문서의 측정은 fib +0.9%, for +2.1%(ReleaseFast, hyperfine 15회)다. [문서] HotSpot의 polling page 방식(평소에는 결과를 버리는 로드 하나, JEP 312 이후 스레드 구조체 로드가 하나 더. 분기는 없고 멈출 때만 페이지 보호로 trap)보다 명령이 많다. 그 방식은 JIT가 낸 네이티브 코드와 신호 처리기를 전제하므로 이식 가능한 C 인터프리터의 선택지가 아니고, fuel처럼 세는 일은 할 수 없다. Cyber는 그 대신 플래그 읽기와 fuel 감소를 한 조건식으로 묶어 검사점 하나가 두 한도를 함께 본다.

검사점 배치의 구멍과 그 메움.

1. F-208(0.4.21): 조건 없는 `while:`에 본문이 `pass`뿐이면 반복이 자기 자신으로 뛰는 `jmp`(오프셋 0)가 된다. 검사가 `offset < 0`에만 있어 interrupt도 fuel도 듣지 않았다. `offset <= 0`으로 고쳤다. 앞으로 뛰는 점프의 오프셋은 0이 될 수 없어 다른 점프의 비용은 그대로다. 이 결함은 "모든 루프는 역방향 점프를 지난다"는 불변식이 "역방향"의 정의(음수인가, 0 이하인가)에서 새었다는 점에서 교훈적이다. 검사점을 back-edge 명령의 의미 안에 넣는 대신 오프셋의 부호로 추론했기 때문이다(8절).
2. 호스트 함수 안: `CALL_HOST`에는 검사점이 없다. 0.4.21이 `cl_thread_interrupted(t)`(`src/lib.zig:101`)를 공개해 오래 막히는 호스트 함수가 스스로 플래그를 보게 했고, `os.cmd`가 그것으로 실행 중인 프로그램을 끝내고 멈춘다(`project_os_cmd.md`). 호스트가 이것을 보지 않으면 여전히 끊을 수 없다.
3. 대기: `zAwait`(`src/vm.zig:1290`)는 0.4.2의 spin 대신 worker 풀의 progress epoch에 잠들고, 깨어날 때마다 플래그를 본다. `time.sleep`과 timer 대기는 100 ms 단위로 잠들며 interrupt를 본다(0.5.10 릴리스 노트). 즉 이 경로의 interrupt 지연 상한은 100 ms다.
4. fuel은 스레드마다 따로 센다. 스크립트가 스레드를 많이 만들면 총량이 늘어난다(`spawn` 자체가 호출이라 상한은 있다).

fuel의 결정성: fuel은 시간이 아니라 검사점 수라서 같은 바이트코드면 같은 지점에서 멈춘다. 그러나 "같은 소스면 같은 바이트코드"는 성립하지 않는다. 실험 E11에서 같은 소스 줄 `print(n)`이 `f` 본문의 원래 자리에서는 `call_host int_fmt`(검사점 없음)로, `f(n + 1)`이 호출자(main과 `f` 자신)에 한 단계 인라인된 자리에서는 `call core.to_print_string`(검사점 하나)으로 내려갔다. 재귀 호출 `call f`도 인라인 때문에 두 단계에 한 번만 남는다. 인라이너의 결정, 0.5.10의 lazy function body(본문을 닿을 때만 컴파일), core의 구현 변경이 모두 fuel 소비를 바꾼다. 에이전트 재현성에 fuel을 쓰려면 "같은 Cyber 빌드 + 같은 소스"까지만 결정적이라고 봐야 한다.

### 4.10 메모리 한도

0.4.5(`b7fdf554`, F-41)부터 VM의 모든 할당은 계수 래퍼 `MemAccount`(`src/mem_account.zig`)를 지난다. 래퍼는 요청을 거부하지 않는다. 한도 검사는 깨끗한 panic으로 끝낼 수 있는 성장 지점에만 있다: 스레드 힙(`Heap.growHeapPages`, `allocBigObject`, `new_byte_buffer`)과 스택(`growStackAuto` · `growStackPrecise`). 한도에 걸린 성장은 'OutOfMemory' panic이고, panic 뒤 `releaseFreePages`와 `resetStack`이 메모리를 돌려주어 같은 한도로 다음 eval이 돈다. [문서: `project_memory_limit.md`]

설계 선택의 요점은 두 가지다. (1) "할당자가 거부하면 VM이 오류를 돌려준다"는 모델을 버렸다. 퍼즈(N번째 할당만 실패)에서 컴파일러 · 런타임의 할당 지점 수백 곳이 실패를 삼키거나 누수하거나 프로세스를 죽였기 때문이다. 대신 한도를 "스크립트가 무언가를 키우는 곳"에서만 본다. (2) 한도는 힙이 아니라 VM 전체 바이트(컴파일러 · 로드한 모듈 약 2 MiB 포함)다. 호스트가 지키려는 것은 프로세스 메모리이기 때문이다. 대가: 컴파일 단계와 호스트 함수의 할당은 세기만 하고 막지 않으며, `fits`와 실제 할당이 원자적이지 않아 spawn 스레드 여럿이 동시에 자라면 한 번의 성장 크기만큼 넘을 수 있다. 스택은 복사 중 옛 블록과 새 블록을 같이 쥐므로 여유의 약 40%까지만 자란다.

### 4.11 `cl_vm_validate`는 세션을 리셋하지 않는다

0.4.4(`707b03e1`, F-05) 전에는 `cl_vm_validate`가 `VM.compile`을 거쳐 `resetVM()`을 불렀다. REPL · 에이전트 루프처럼 `persist_main`으로 상태를 잇는 세션에서 검증만 해도 이월된 지역과 선언이 사라졌다. 지금의 `VM.validate`(`src/vm.zig:427`)는 eval과 같은 `cont` 컴파일을 현재 세션 위에 하고, 실행하지 않으며, 검증한 소스의 선언은 `main_discarded`로 다음 eval에 넘기지 않는다. 코드 생성은 건너뛰지 않는다: 검증 중 처음 로드된 모듈과 템플릿 인스턴스를 다음 eval이 그대로 부를 수 있어야 하기 때문이다. 그 모듈의 `@init`은 검증에서 돌지 않고 다음에 실제로 도는 프로그램이 `rt_ready && !rt_inited` 조건으로 대신 돌린다. [문서: `project_vm_validate.md`] VM 런타임 관점의 요점은 "컴파일 결과(청크, 바이트코드)의 수명"과 "실행 상태(전역 초기화)의 수명"을 분리해야 했다는 것이다. 청크는 VM이 끝날 때까지 남는다(eval마다 약 9.6 KB, `project_memory_limit.md` "eval마다 남는 메모리").

### 4.12 SIMD 문자열 검색과 F-160

`str.index`는 `src/string.zig`의 `indexOf`(`:310`)로 가고, 첫 바이트와 마지막 바이트를 동시에 거르는 SIMD strstr(0x80.pl 방식)을 `std.simd.suggestVectorLength(u8)` 크기(NEON 16, AVX2 32, AVX-512 64)로 돈다. 0.4.2 이후 8개 벡터씩 `@reduce(.Min)`으로 축약하는 2단계 루프를 더해 첫 바이트가 드문 입력(`index_rare`)에서 57 → 33 ms가 됐다(Apple Silicon, `project_string_index_simd.md`). [문서]

F-160(0.4.14, `4d47ac76`)은 이 장의 이식성 주제의 표본이다. 한 바이트 검색 `indexOfCharSimdFixed4`가 AVX2용 inline asm이었는데, 128바이트 블록의 넷째 32바이트(96 ~ 127)에서 맞으면 셋째 벡터의 마스크(0)로 `@ctz`를 계산해 `블록 시작 + 128`을 돌려줬다. 또 뒤의 asm 문이 앞 asm 문의 `ymm1` ~ `ymm3`을 선언 없이 읽었다. 배포된 Linux x64 바이너리에서 `s.split('\n')`이 두 줄을 이어 붙이는 식으로 조용히 틀렸고, arm64와 AVX2 없는 x86_64는 맞았다. CI의 문서 생성 단계가 `endswith` 하나를 빠뜨린 것에서 발견됐다. 수정은 asm을 Zig `@Vector` 코드로 바꾸는 것이었고(LLVM이 같은 `vpcmpeqb` · `vpor` · `vpmovmskb`를 낸다는 주석, `src/string.zig:138`), 테스트는 벡터 크기 16 · 32 · 64를 모두 돌려 이 기계에 없는 x86 경로의 논리도 확인한다. 이 장의 실험 기계는 aarch64뿐이라 AVX2 경로는 실행하지 못했다. 교훈은 "아키텍처별 손 최적화 경로는 그 아키텍처의 CI에서 같은 테스트가 돌 때만 안전하다"는 것이고, F-220(`IDIV`)과 같은 축이다.

### 4.13 성능: 시작 비용이 일급 지표다

0.4.3 → 0.5.9 사이에 본문 실행 시간은 그대로였는데 wall time은 모든 벤치에서 12 ~ 52% 늘었다. 늘어난 만큼이 거의 컴파일 시간이었다: core · std가 커지는 만큼 쓰지 않는 함수 본문의 sema · 코드 생성이 모든 프로그램의 시작 비용이 됐다(`use os` + `print(1)`에서 컴파일하는 함수 696개 가운데 도달하는 것은 약 119개). 0.5.10은 core · std 본문을 IR이 처음 가리킬 때(`call`, 함수 값, `release`, trait 구현 해석)만 검사 · 생성하게 바꿨고, `use os` + `print(1)`이 17.8 ms에서 9.8 ms가 됐다(M1 Max, ReleaseSafe, hyperfine). 사용자 소스는 지금도 모두 검사한다. [문서: `project_startup_compile_cost.md`]

이 장에서 다시 잰 값(M1 Max, ReleaseSafe, `c2e4dbd0`). wall time은 hyperfine `-N -w 3 -r 20`의 평균, 본문 시간은 스크립트가 찍는 `time:`의 15회 중앙값이다. 벤치 파일은 `src/test/bench/`의 것을 그대로 썼고, wall time용 `*_nt.cy`는 `os.now()` 줄만 뺀 것이다. [실행]

| 대상 | macOS wall | Linux(musl, OrbStack) wall | macOS 본문 |
|---|---|---|---|
| `print(1)` | 7.3 ms | 4.0 ms | |
| `use os` + `print(1)` | 9.8 ms | 5.6 ms | |
| fib(30) | 29.0 ms | 26.7 ms | 21.3 ms |
| for(100만 append + 합) | 36.7 ms | 36.9 ms | 28.1 ms |
| `string/index` | 75.1 ms | 84.4 ms | 55.3 ms |
| `string/index_rare` | 51.8 ms | 64.6 ms(±14.4) | 35.0 ms |

비교로 같은 기계의 fib(30) 본문 시간(15회 중앙값): Lua 5.5.1 47.8 ms, LuaJIT 인터프리터(`-joff`) 35.4 ms, LuaJIT(JIT) 5.8 ms, CPython 3.15.2 74.9 ms. Cyber의 21.3 ms는 인터프리터들보다 빠르지만 공정한 비교는 아니다. Cyber의 인라이너가 재귀를 한 단계 펼쳐 실제 `call` 수를 절반 가까이로 줄이고(4.5절의 덤프), 정적 타입이라 덧셈 명령에 태그 검사가 없다. 동적 언어 VM과의 차이는 dispatch 구조보다 이 두 요인에서 온다고 보는 것이 맞다(분리해 재지는 않았다).

플랫폼 차이 두 가지. (1) Linux 바이너리의 시작이 3 ms 남짓 빠르다. 정적 musl 빌드라 dyld가 없고, musl 타깃은 FFI가 기본으로 꺼져(`build.zig:398` `.ffi = ... !target.abi.isMusl()`) 시작 때 TinyCC로 libc 트램펄린을 컴파일하는 `initBindLib`(약 1.1 ms, 결정 문서)가 없다. (2) 같은 이유로 Linux musl 바이너리에서는 `os.now()`가 'Calling an extern function requires FFI, which this build disables (-Dffi=false).' panic이다. `os.now`가 Linux에서 `lc.clock_gettime` extern을 부르기 때문이다(`src/std/os.cy:1043`). 배포 Linux 바이너리는 `x86_64-linux-gnu`라 해당하지 않지만, musl · FFI 없는 임베딩에서 시간 측정 API가 없다는 뜻이다(발견 D-3).

## 5. 소스 읽기 지도

1. `src/vm.h:145` ~ `148`, `:150` ~ `316`, `:860` ~ `950`: 프레임 상수, opcode 표, C `Thread`, `ZThread` · `ZVM`, `ResultCode`.
2. `src/vm.c:274` ~ `400`: `ipow`, `sextBits` · `fitsBits`, `panicStaticMsg`, `INT_OVF_BINOP`, `FIBER_SWITCH_OUT`, `RETURN`, `CHECKPOINT`.
3. `src/vm.c:472` ~ `690`: `execBytecode` 머리, `jumpTable`, `NEXT` · `CASE`, 두 레지스터 변수.
4. `src/vm.c:935` ~ `1110`: `JUMP`, `CHK_STK`, `CALL`, `CALL_HOST`, `CALL_TRAIT`, `RET*`, `CALL_PTR`, `CALL_UNION`. 4.5절 그림을 손으로 다시 그린다.
5. `src/vm.c:1741` ~ `1925`: 시프트, `IDIV` · `IMOD` · `Pow`, overflow 검사 명령, `F2I`.
6. `src/thread.zig:870` ~ `960`: `handleExecResult`, `handleInterrupt`, `handleStop`, `resetStop`, `exec_auto`.
7. `src/thread.zig:1368` ~ `1530`: `growStackAuto`, `stack_panic`, `patchFiberPtrs`, `growStackPrecise`. 그리고 `src/thread.zig:162`(`patch_frame_ptrs`), `:282`(`get_ptr_layout`).
8. `src/thread.zig:45` ~ `110`, `:309` ~ `360`, `src/heap_value.zig:663`: `panic`, `freeHeapPages`, `destroyObject(fatal)`.
9. `src/thread.zig:1578` 이하와 `:1750` ~ `1850`: `unwindStack`, `prev_context`, `getFrame`, `FrameType`, `CallInfo`. `src/debug.zig:46`, `:97`, `:565`, `:653` ~ `700`, `:725`.
10. `src/lib.zig:101` ~ `110`, `:457` ~ `505`: `cl_thread_interrupted`, `cl_vm_add_cleanup`, `cl_vm_interrupt`, `cl_vm_set_fuel`, `cl_vm_set_memory_limit`, `cl_vm_set_stack_limit`. `src/mem_account.zig` 전체(119줄).
11. `src/vm.zig:565`, `:749` ~ `880`, `:1290` ~ `1345`: `stopSpawnedThreads`, `eval`, `prepEval`, `exec_bytecode`, `zAwait`.
12. `src/string.zig:138` ~ `176`, `:310` ~ `340`: F-160 수정 지점과 `indexOf`.

읽다가 막히면 `cyber compile x.cy`로 그 명령이 어떤 소스에서 나오는지 먼저 본다. 0.4.2 장 시절과 달리 덤프의 피연산자는 이제 믿어도 된다(F-62, 2026-11-06 `ca4ea5b8`).

## 6. 실험

모든 `.cy` 예제는 macOS 바이너리와 Linux 바이너리로 돌렸다. stdout 뒤에 stderr를 이어 붙이고 마지막 줄에 종료 코드를 적었다. 특별히 적지 않으면 두 플랫폼의 출력이 같다(경로 접두만 지웠다).

### E1. 정수 산술의 의미 (`a2_ovf.cy`)

```
fn id(x int) -> int:
    return x

max := id(int.max)
print('max.wrapping_add(1) = %{max.wrapping_add(1)}')
print('max.checked_add(1)  = %{max.checked_add(1) ?else -1}')
print('min % -1           = %{id(int.min) % id(-1)}')
print('7 / -2 = %{id(7) / id(-2)}, -7 % 2 = %{id(-7) % id(2)}')
print('-8 >> 1 = %{id(-8) >> 1}')
print('1 << 64 = %{id(1) << 64}')
print('r64 wrap = %{r64(id(int.max)) + r64(1)}')
print(max + 1)
```

```
max.wrapping_add(1) = -9223372036854775808
max.checked_add(1)  = -1
min % -1           = 0
7 / -2 = -3, -7 % 2 = -1
-8 >> 1 = 9223372036854775804
1 << 64 = 1
r64 wrap = 0x8000000000000000
panic: Integer overflow.

a2_ovf.cy:12:7 main:
print(max + 1)
      ^
rc=1
```

`/`는 0 쪽으로 자르고, `% -1`은 0, `>>`는 논리 시프트, `1 << 64`는 `1`(횟수가 64 이상인 C 시프트의 UB를 aarch64 하드웨어가 mod 64로 처리한 결과, 8절. 2026-12-11부터 `0`), raw는 감기고, `int`의 `+`는 panic이다.

### E2. `int.min / -1`, 단항 `-`, 좁은 정수 (`a3_divmin.cy`, `a7_neg.cy`, `a4_i8.cy`)

```
fn id(x int) -> int:
    return x
print(id(int.min) / id(-1))
```
```
panic: Integer overflow.

a3_divmin.cy:3:7 main:
print(id(int.min) / id(-1))
      ^
rc=1
```

`a7_neg.cy`의 `print(-id(int.min))`도 같은 'Integer overflow.' panic(3:7)이다.

```
fn id8(x i8) -> i8:
    return x
a := id8(100)
print(a.wrapping_add(100))
print(a + a)
```
```
-56
panic: Integer overflow.

a4_i8.cy:5:7 main:
print(a + a)
      ^
rc=1
```

0.4.2에서 같은 `i8 100 * 2`류는 조용히 `-56`이었다. 이제 감김은 `wrapping_add`로만 얻는다.

### E3. float → int (`a5_f2i.cy`)

```
fn idf(x float) -> float:
    return x
print(int(idf(-2.9)))
print(int(idf(1e30)))
```
```
-2
panic: The float is NaN or out of the range of `int`.

core:727:17 Int.@init:
        i_64 := @floatToInt(float, x)
                ^
a5_f2i.cy:4:7 main:
print(int(idf(1e30)))
      ^
rc=1
```

0.4.2 장의 관찰(`1e30 → 9223372036854775807`, arm64의 포화 변환)은 C UB의 한 표현이었고, 이제 두 아키텍처에서 같은 panic이다.

### E4. 컴파일 타임 overflow (`a6_ct.cy`, `d1_ct_i8.cy`, `d2_ct_shift.cy`)

```
const k = int.max + 1
print(k)
```
```
CompileError: Integer overflow.

a6_ct.cy:1:11:
const k = int.max + 1
          ^~~~~~~~~~~
rc=1
```

`const a = i8(127)` · `const z = a + i8(1)`도 같은 컴파일 오류(2:11)이고, `const z = (1 << 63) >> 1`은 `4611686018427387904`(논리 시프트)다. 매뉴얼 `docs/docs.md:6357`의 "an integer wraps at its width"와 어긋난다(발견 D-1).

### E5. 깊은 재귀와 폭주 재귀 (`b1_deep.cy`, `b2_runaway.cy`)

```
fn sum(n int) -> int:
    if n == 0:
        return 0
    return n + sum(n - 1)
print(sum(1000000))
```

`500000500000`, rc=0. macOS 0.06 s · 최대 RSS 94 MB(`/usr/bin/time -l`), Linux 0.07 s · 89 MB(busybox `time -v`).

```
fn f(n int) -> int:
    return f(n + 1) + 1
print(f(0))
```
```
panic: Stack overflow. The stack limit is 134217728 bytes.

b2_runaway.cy:2:12 f:
    return f(n + 1) + 1
           ^
(같은 프레임 39개 더)
... 2097111 frames omitted ...
b2_runaway.cy:2:12 f:
    return f(n + 1) + 1
           ^
(같은 프레임 38개 더)
b2_runaway.cy:3:7 main:
print(f(0))
      ^
rc=1
```

macOS 0.23 s · 최대 RSS 371 MB(3회 같음), Linux 0.28 ~ 0.31 s · 358 MB. 0.4.2에서 같은 프로그램은 1초에 RSS 4.5 GB까지 자라다 `alarm`에 죽었다. omitted 앞뒤로 40줄씩인 것은 `trace_edge_frames` 20개의 compact frame이 인라인된 재귀 한 단계 때문에 두 줄씩 찍히기 때문이다(`cyber compile`의 `fn f`가 `call` 하나에 `add_i16_ovf` 넷, `ret` 둘).

### E6. trace: 인라인 프레임과 호스트 panic (`c1_trace.cy`, `c2_hostpanic.cy`)

```
fn inner(x int) -> int:
    return 10 / x

fn outer(x int) -> int:
    return inner(x) + 1

print(outer(0))
```
```
panic: Division by zero.

c1_trace.cy:2:12 inner:
    return 10 / x
           ^
c1_trace.cy:5:12 outer:
    return inner(x) + 1
           ^
c1_trace.cy:7:7 main:
print(outer(0))
      ^
rc=1
```

`inner`와 `outer`가 인라인돼도 세 프레임이 다 나온다(`getInlineSite`). 호스트 함수 `panic('boom at the bottom')`을 `down(0)`에서 부르면 trace는 `c2_hostpanic.cy:3:9 down:`에서 시작하고 호스트 프레임 줄은 없다. `CALL_HOST`의 `RETURN(RES_PANIC)`이 `t->c.pc/fp`를 VM 프레임으로 덮어쓴 뒤 unwind가 시작되기 때문이다.

### E7. 호스트 함수 값 (`c3_fnhost.cy`, F-11)

```
use math
g := math.sqrt
print(g(16.0))
```

`4.0`, rc=0. 0.4.2에서는 'Segmentation fault at address 0x4020000000000000'이었다.

### E8. 간접 호출 아래 스택 이동 (`c4_ptrpatch.cy`, F-10)

```
fn rec(n int) -> int:
    if n == 0:
        return 0
    return rec(n - 1) + 1

type Fn1 = fn(int) -> int

fn via_ptr(f Fn1, p &int) -> int:
    r := f(200000)
    return r + p.*

x := 42
p := &x
print(via_ptr(rec, &x))
print(p.*)
```

`200042`, `42`, rc=0. `f(200000)`은 `call_ptr`이고 그 아래 재귀가 스택을 여러 번 옮긴다. 인자 `p`(via_ptr 프레임)와 main의 `p`가 모두 보정됐다. 이동이 실제로 일어났는지는 이 예제가 직접 보이지 않는다. 저장소 테스트 `src/test/functions/stack_grow_ptr_patch.cy`가 같은 구조로 2만 프레임 이동에 기대며, 수정 전에는 `-6148914691236497205`(`0xAAAA…` 계열)를 읽었다(결정 문서).

### E9. generator 안의 panic (`c5_genpanic.cy`, F-03)

```
generator fn gen() -> int:
    yield 1
    panic('inside generator')

g := gen()
total := 0
while g.next() |v|:
    total += v
print(total)
```
```
panic: inside generator

c5_genpanic.cy:3:5 gen:
    panic('inside generator')
    ^
core:6277:12 Generator.next:
    return @gen_next(self.*)
           ^
c5_genpanic.cy:7:7 main:
while g.next() |v|:
      ^
rc=1
```

0.4.2에서는 'incorrect alignment'로 호스트가 죽었다. gen 프레임의 callinfo 위치를 `ret_size == 1`로 가정하던 unwind가 `FrameInfo.prev_context()`로 바뀌었다. 0.4.2의 `#[generator]` 속성은 이제 'The `#[generator]` attribute was replaced by `generator fn`.' 파스 오류다.

### E10. `meta.stack_trace()` (`c6_meta.cy`, F-31)

```
use meta
fn inner(n int) -> int:
    if n == 0:
        print(meta.stack_trace())
        return 0
    return inner(n - 1) + 1
print(inner(2))
```
```
c6_meta.cy:4:15 inner:
        print(meta.stack_trace())
              ^
c6_meta.cy:6:12 inner:
    return inner(n - 1) + 1
           ^
c6_meta.cy:6:12 inner:
    return inner(n - 1) + 1
           ^
c6_meta.cy:7:7 main:
print(inner(2))
      ^

2
rc=0
```

0.4.2에서는 `<host>: stack_trace` 줄이 있고 바깥 두 프레임(`inner(2)`, `main`)이 빠졌다. 이제 가장 안쪽 호스트 프레임만 빼고 나머지가 모두 나온다.

### E11. 임베딩: fuel, interrupt, stack limit, memory limit (`host.c`)

`c2e4dbd0`의 `libcyber.a`(ReleaseSafe)에 링크한 C 호스트다. 핵심만 싣는다.

```c
cl_vm_set_fuel(vm, 5);
run(vm, "fuel=5 loop", "i := 0\nwhile true:\n    i += 1\n    print(i)\n");
run(vm, "fuel=5 recursion", "fn f(n int) -> int:\n    print(n)\n    return f(n + 1)\nprint(f(0))\n");
run(vm, "fuel=5 while:pass", "while:\n    pass\n");
cl_vm_set_fuel(vm, 0);
run(vm, "fuel=0 after", "print('same VM runs again')\n");

run_interrupted(vm, "interrupt while:pass", "while:\n    pass\n");   // 300 ms 뒤 다른 스레드에서 cl_vm_interrupt

cl_vm_set_stack_limit(vm, 1024 * 1024);
run(vm, "stack 1 MiB depth 1000", ...f(1000)...);
run(vm, "stack 1 MiB depth 200000", ...f(200000)...);
cl_vm_set_stack_limit(vm, 0);

size_t base = cl_vm_memory_used(vm);
cl_vm_set_memory_limit(vm, base + 4 * 1024 * 1024);
run(vm, "memory +4 MiB append", "xs := Array[int]{}\nwhile true:\n    xs.append(1)\n");
run(vm, "memory +4 MiB small", "xs := Array[int]{}\nfor 0..1000 |i|:\n    xs.append(i)\nprint(xs.len())\n");
```

macOS와 Linux 출력이 같다.

```
1
2
3
4
5
6
[fuel=5 loop] CL_ERROR_INTERRUPT 'panic: Out of fuel.' (fast)
0
1
2
3
4
[fuel=5 recursion] CL_ERROR_INTERRUPT 'panic: Out of fuel.' (fast)
[fuel=5 while:pass] CL_ERROR_INTERRUPT 'panic: Out of fuel.' (fast)
same VM runs again
[fuel=0 after] CL_SUCCESS (fast)
[interrupt while:pass] CL_ERROR_INTERRUPT 'panic: Interrupted.' (slow)
    elapsed about 300 ms
1000
[stack 1 MiB depth 1000] CL_SUCCESS (fast)
[stack 1 MiB depth 200000] CL_ERROR_PANIC 'panic: Stack overflow. The stack limit is 1048576 bytes.' (fast)
[memory +4 MiB append] CL_ERROR_PANIC 'panic: OutOfMemory' (fast)
1000
[memory +4 MiB small] CL_SUCCESS (fast)
memory used: grew by less than 256 KiB after the panic
rc=0
```

읽는 법. (1) 루프: `cyber compile`로 보면 `print(i)`가 main에 인라인돼 `call_host int_fmt` · `prints_`만 남는다(검사점 없음). 반복마다 검사점은 역방향 `jump` 하나이고, 5개가 통과한 뒤 여섯째에서 멈추므로 `print`가 6번 돈다. 0.4.2 장의 Q6이 실행하지 못했던 "N번 통과, N+1번째에서 멈춤"의 실행 확인이다. (2) 재귀: 인라이너가 `f`를 호출자에 한 단계 펼쳐서, main은 `f(0)`의 본문을 품고 `call f(1)`을, `fn f`는 자기 본문 뒤에 `f(n + 1)`의 본문을 품고 `call f(n + 2)`를 낸다(`cyber compile`로 확인). 인라인된 사본의 `print`는 `call core.to_print_string`(검사점), 원래 본문의 `print`는 `call_host int_fmt`(검사점 없음)다. 검사점 순서는 main의 `to_print_string`(0 출력), `call f(1)`, `f(1)` 안의 `to_print_string`(1은 host 경로로 이미 출력, 여기서 2 출력), `call f(3)`, `f(3)` 안의 `to_print_string`(3, 4 출력)까지 다섯이 통과하고 여섯째인 `call f(5)`에서 멈춘다. 실제 `call f`는 셋뿐이다. 같은 `print(n)`이 문맥에 따라 다른 fuel을 쓴다(4.9절의 결정성 논의). (3) `while: pass`는 F-208 수정으로 fuel과 interrupt 둘 다 듣는다. (4) 한도에 걸린 eval 뒤에 같은 VM이 계속 돈다. 0.4.2 장에서 `os.cmd` 중단도 넣으려 했으나 이 호스트의 기본 모듈 로더에는 `os`가 없어('Failed to load module: os') 뺐다. 그 경로는 저장소의 `src/cli.zig:637` 테스트 "cl_vm_interrupt stops a running os.cmd and its programs."가 덮는다. [판독]

### E12. 성능

4.13절의 표가 결과다. 측정 명령은 `hyperfine -N -w 3 -r 20 'cyber X.cy'`(Linux는 컨테이너 안에 `apk add hyperfine`)와 `med.sh 15 cyber X.cy`(`time:` 줄의 중앙값)다. Linux에서 본문 시간을 재지 못한 것은 이 측정의 부수 발견(`os.now()`가 musl · FFI 없는 빌드에서 panic, D-3) 때문이다.

### E13. 해 볼 것

1. E11의 루프를 `print(i)` 대신 `print('%{i}')`로 바꾸고 fuel 5에서 몇 줄이 찍히는지, `cyber compile`의 `--start`에서 `call`이 몇 개인지 대응시킨다.
2. `cl_vm_set_memory_limit`을 `cl_vm_memory_used(vm)`보다 낮게 두고 할당 없는 스크립트가 도는지 본다(결정 문서 결정 4).
3. `zig cc -S -O2 -DCGOTO=1 -DTRACE=0 src/vm.c`(첫머리 주석의 명령)로 `Code_MulOvf`와 `Code_MUL` 핸들러를 비교해 overflow 검사의 명령 수를 센다.

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

| 릴리스 · 커밋 | 바뀐 것 | 근거 |
|---|---|---|
| 2026-11-04 `a2236c78`, `c8d85d6f` | generator 프레임 보존, generator panic의 unwind(F-01 · F-03) | 07장, `docs/study/10-findings-register.md` |
| 0.4.4 `dfaab96a` | `FN_HOST`의 `1 << 63` UB(F-11) | 4.5절 |
| 2026-11-06 `b4145397`, `7a7ee183` | JIT 잔재 · `vm.h` `Fiber` 등 죽은 코드 삭제(F-61) | `docs/study/10-findings-register.md` |
| 0.4.4 `f03cf24c` | 스택 상한 128 MiB와 'Stack overflow.' panic, trace 상한(F-40) | `project_stack_limit.md` |
| 0.4.4 `c94f1569` | 스택 이동 포인터 보정: main 프레임과 간접 호출(F-10) | `project_stack_ptr_patch.md` |
| 0.4.4 `707b03e1` | `cl_vm_validate`가 세션을 리셋하지 않음(F-05) | `project_vm_validate.md` |
| 0.4.4 `ba0d496d` | fuel 의미 "N 통과, N+1번째 멈춤" 문서 확정(F-42) | `docs/releases/0.4.4.md` |
| 0.4.5 `b7fdf554`, `87248791` | 메모리 한도 `MemAccount`, 할당 실패의 정의된 동작(F-41) | `project_memory_limit.md`, `project_compile_alloc_failure.md` |
| 0.4.5 `7af466ad`, `c1485c82` | 좁은 정수의 `/` `%` `>>` 확장(F-82), `ASR` opcode | `docs/study/10-findings-register.md` |
| 0.4.7 `f380f08e`, 0.4.8 `8de18b05` | stackful fiber(`FIBER_RESUME` · `SUSPEND`, fiber별 스택), `CL_AWAIT`로 eval 중단 · 재개 | 07장, `project_coroutines.md` |
| 0.4.13 | wasm32 · choice · cancel pad의 포인터 보정(F-156 ~ F-159) | `docs/releases/0.4.13.md` |
| 0.4.14 `4d47ac76` | AVX2 바이트 검색(F-160) | `docs/releases/0.4.14.md` |
| 0.4.21 `10f68eaa` | 빈 `while:`의 오프셋 0 점프도 검사점(F-208), `cl_thread_interrupted`, `cl_vm_add_cleanup` | `docs/releases/0.4.21.md`, `project_vm_interrupt.md` |
| 0.5.0 `b38209a3`, `5e60661f` | 부호 있는 정수 overflow panic, `wrapping_*` · `checked_*`, `min / -1` · `% -1`(F-219 · F-220), float → int 범위 panic(F-222) | `project_int_overflow.md` |
| 0.5.7 `24dfa159` | `CHK_ERR_SET`: `#[bind]` 함수가 준 오류가 선언한 error set에 드는지 검사 | 02장 |
| 0.5.10 `2beeca73` | 스레드별 timer, scope 시한. timer 대기는 100 ms 단위로 interrupt를 본다 | `project_schedule.md` |
| 0.5.10 | core · std 함수 본문의 lazy 컴파일, `use os` + `print(1)` 17.8 → 9.8 ms | `project_startup_compile_cost.md` |

방향은 일관된다. 0.4.x 전반은 "호스트를 죽이는 경로"(F-03, F-11, F-40, F-41, F-220)와 "조용히 틀린 값"(F-10, F-82, F-160)을 닫았고, 0.4.x 후반 ~ 0.5.x는 그 위에 의미를 정했다(overflow, float 변환, 오류 집합 검사). VM 구조 자체(dispatch, 프레임, `RETURN(code)` 탈출)는 0.4.2와 같다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 시프트 횟수는 아직 C의 UB 위에 있다. `LSL` · `LSR`은 `right & 0xff`로 자르고 C `<<` · `>>`를 그대로 쓴다(`src/vm.c:1741`, `1746`). 64 ~ 255는 C에서 정의되지 않고, E1의 `1 << 64 = 1`은 aarch64의 mod 64 동작이다. x86_64의 `shl`도 mod 64라 지금은 같은 값일 가능성이 높지만, 컴파일러가 이 UB를 이용해 핸들러를 바꾸면(F-11의 `FN_HOST`가 정확히 그랬다) 조용히 달라진다. 컴파일 타임 평가가 같은 값을 내는지도 확인할 일이다. 연구 질문: Zig처럼 횟수 타입을 `u6`로 제한하는가, Java처럼 `& 63`을 의미로 정하는가, Rust처럼 debug에서 panic · release에서 횟수를 폭으로 mask하는가. 지금의 "부호 있는 `>>`는 논리 시프트"(`docs/docs.md:558`이 명시)와 함께 정할 문제다. (2026-12-11 고침: Go처럼 폭 이상이면 `<<` · `>>`는 0, `asr`은 부호. 음수 횟수는 큰 횟수. cte도 같다. O-22)
2. 검사점 배치의 충분조건. 현재 불변식은 "모든 루프는 오프셋 <= 0인 `JUMP`를 지나고 모든 재귀는 `CALL` 계열을 지난다"이고, F-208은 그 불변식이 명령의 의미가 아니라 오프셋의 부호에서 추론되었기 때문에 샜다. 구조적 대안은 back-edge 전용 opcode(`LOOP`)를 두어 bc_gen이 루프에만 내게 하는 것이다(CPython 3.11 이후의 `JUMP_BACKWARD`가 이 분리이고 eval breaker 확인이 그 명령에 붙어 있다. Lua 5.4는 수치 `for`에만 전용 `OP_FORLOOP`를 두고 `while`은 음수 오프셋의 `OP_JMP`라 Cyber와 같은 처지다). 또 호스트 함수가 VM을 다시 부르는 경로(`callFunc2`)의 재귀는 `CALL_HOST`에 검사점이 없어 안쪽 `CALL`에서만 잡힌다.
3. panic의 의미. sweep은 이중 해제가 없고 빠르지만 스크립트 소멸자를 돌리지 않는다. 호스트 자원은 `cl_vm_add_cleanup`에 기대고, 스크립트가 직접 연 자원(소멸자로 닫히는 `File`류)은 panic 경로에서 닫히는지가 표준 라이브러리 구현에 달려 있다. 같은 eval에서 cancel은 소멸자를 돌고 panic은 안 도는 비대칭을 문서가 사용자에게 어떻게 약속하는지가 열려 있다. "panic 중 panic"은 여전히 `std.debug.panic("Panic during unwinding. TODO: Abort.")`으로 호스트를 끝낸다(`src/thread.zig:888`).
4. fuel의 결정성 범위(4.9절, E11). 인라인 결정과 lazy body가 fuel 소비를 바꾼다. 에이전트 재현성을 위해 fuel을 "검사점 수"가 아니라 "소스 수준 사건 수"(반복, 사용자 함수 호출)로 정의할 수 있는가. 인라이너가 검사점을 보존(인라인된 호출 자리에 fuel 감소만 남김)하면 가능하지만 비용이 든다.
5. `ptr_table` 의존. 스택 이동의 정확성이 컴파일러 표의 완전성에 걸려 있고, 그 표는 이동이 일어날 때만 시험된다. C 콜백 재진입 아래의 이동은 재현되지 않은 위험으로 남아 있다(`project_stack_ptr_patch.md` "남은 것"). 대안으로 결정 문서도 테스트도 다루지 않은 것은 가상 메모리 예약으로 스택을 고정 주소에 두는 방식이다(상한이 이미 있으므로 128 MiB 예약은 64비트에서 싸다). wasm32에는 쓸 수 없다.
6. 메모리 한도의 정확도. `fits`와 할당이 원자적이지 않고, 컴파일 단계 · 호스트 함수 할당은 막지 않는다. 한도가 "넘으면 panic"이 아니라 "다음 성장에서 panic"이라는 점은 상한이 엄격하지 않다는 뜻이다(측정한 초과는 여유의 절반 이하, 결정 문서).
7. 아키텍처별 의미 차이를 남기지 않는 방법. F-160(AVX2 asm), F-220(`idiv`), F-222(`cvttsd2si`류), 1번의 시프트는 모두 "한 아키텍처에서만 드러나는 결함"이다. 이 장의 실험은 aarch64뿐이었다. x86_64 CI에서 behavior 테스트가 도는 것이 현재의 방어선이다.
8. 죽은 코드: `vm.h`의 NaN-boxing 매크로, `value.zig`의 없는 메서드를 부르는 함수들, `runtime.zig`의 `prepThrowError`, `SAVE_STATE` · `RESTORE_STATE`(`src/vm.c:400`, 없는 `vm->c.curPc`), 컴파일되지 않는 `switch` 경로. 모두 실행에는 영향이 없지만, Zig의 lazy analysis 덕에 "컴파일된다"가 "옳다"를 뜻하지 않는다는 점을 보여 준다.
9. debug sym 조회는 선형이다(`src/debug.zig:97`). panic 비용이 함수 수에 비례한다. 에이전트 루프에서 panic이 잦은 스크립트라면 측정할 가치가 있다.

### 8.1 이 장에서 찾은 문서 불일치와 결함 후보

| 번호 | 내용 | 근거 | 성격 |
|---|---|---|---|
| D-1 | 매뉴얼 `docs/docs.md:6357`이 컴파일 타임 평가에서 "an integer wraps at its width"라고 적는다. 0.5.0부터 부호 있는 정수의 넘침은 'Integer overflow.' 컴파일 오류다 | 실험 E4(`int`, `i8` 둘 다) | 문서 불일치 [실행] |
| D-2 | NaN-boxing 잔재: `src/vm.h:31` ~ `136`의 매크로(밖에서 0회 사용, `VALUE_IS_CLOSURE`는 없는 필드 참조), `src/value.zig:40`의 "NaN tagging" 주석, 없는 `isFloat`를 부르는 `bothFloats` · `getPrimitiveTypeId` · `isFloatOrPointer`, `src/runtime.zig:263` `prepThrowError`의 `c.c.curFiber`, `src/vm.c:400`의 `SAVE_STATE` · `RESTORE_STATE` | `rg` 사용처 조사 | 죽은 코드 [판독] |
| D-3 | musl 타깃은 FFI가 기본으로 꺼져 `os.now()`가 'Calling an extern function requires FFI, ...' panic이다. Linux에서 `clock_gettime`을 extern으로 부르기 때문이다. 배포 바이너리(gnu)에는 해당하지 않는다 | E12 측정 중 Linux musl 바이너리에서 재현 | 기능 공백 [실행] |
| D-4 | `-DCGOTO=0`(switch dispatch) 경로가 여전히 컴파일되지 않는다(`src/vm.c:669` `goto beginSwitch` 뒤 세미콜론 누락) | `zig cc -fsyntax-only -DCGOTO=0` | 잠재 결함 [실행] |
| D-5 | `LSL` · `LSR`이 64 ~ 255의 시프트 횟수를 C UB 그대로 쓴다(`right & 0xff`). 0.5.0이 나눗셈 · float 변환에서 닫은 종류의 구멍이 시프트에 남아 있다 | 8절 1번, E1 | 이식성 구멍 [판독 + aarch64 실행] (2026-12-11 고침: 폭 이상이면 `<<` · `>>`는 0, O-22) |

## 9. 이해도 확인 Q&A

### Q1. 정적 타입 인터프리터가 태그를 지워서 얻는 것과 잃는 것을, Cyber 코드의 구체적인 지점으로 말하라.

얻는 것: 명령에 태그 검사가 없다(`Add`는 로드 둘 · 덧셈 · 저장). 큰 값을 박싱 없이 여러 슬롯에 펼친다(`str` 3슬롯, `MOV_N`). 잃는 것: 런타임이 슬롯의 의미를 모른다. 스택 이동은 `ptr_table`(`push_site_ptr_layout`)에, panic 정리는 힙 페이지 순회에 기대고, 표의 누락이 곧 메모리 오류다(F-10, F-156 ~ F-159). 좁은 정수의 위쪽 비트가 미정이라는 규약이 생기고, 그것을 어긴 명령이 조용히 틀린다(F-82). 디버깅 도구도 값을 스스로 출력할 수 없다(덤프는 타입 정보를 따로 읽어야 한다).

### Q2. `AddOvf`가 64비트 `__builtin_add_overflow`만으로 충분하지 않은 이유는?

`i8` · `i16` · `i32`도 같은 64비트 레지스터와 같은 명령을 쓰기 때문이다. 64비트 연산은 `i8` 범위를 넘어도 넘치지 않으므로 `fitsBits(res, bits)`로 폭 검사를 따로 해야 한다. 또 입력의 위쪽 비트가 정의되지 않았으므로(`a + a`의 결과가 그대로 다음 연산에 들어올 수 있다) `sextBits`로 먼저 정규화해야 한다. 정규화 없이 64비트 값을 그대로 더하면 이전 연산의 쓰레기 비트가 overflow 판정을 바꾼다.

### Q3. Rust는 release에서 wrap을 기본으로 둔다. Cyber가 항상 검사하는 선택을 비용 모델로 정당화하라. 반론도 하나 들라.

네이티브 코드에서 overflow 검사는 덧셈 하나에 분기 하나를 더하고 벡터화를 막아 상대 비용이 크다. 인터프리터에서는 명령마다 dispatch(간접 분기), 피연산자 로드, 결과 저장이 이미 있어 검사가 더하는 몇 명령의 상대 비용이 작다. 측정으로 0.4.3 → 0.5.10의 fib · for 본문 시간이 1 ms 안팎에서 변하지 않았다. 반론: 인라이너와 레지스터 할당이 더 좋아져 dispatch 비용이 줄면(superinstruction, JIT) 검사의 상대 비용은 커진다. 또 `s += 1` 하나가 4단위에서 5단위가 되어 함수 본문 크기 한계(점프 오프셋 32767단위, F-09)에 더 빨리 닿는다.

### Q4. `cl_vm_interrupt`를 부른 뒤 VM이 멈추기까지의 최악 지연을 경로별로 나열하라.

(1) 바이트코드만 도는 경우: 다음 검사점까지. 검사점 없는 직선 코드의 길이는 함수 본문 크기(점프 거리 한계)로 묶이지만 그 안의 명령 하나가 오래 걸릴 수 있다(`CMP_STR`의 긴 비교, `memcpy`류). (2) 호스트 함수 안: 호스트가 `cl_thread_interrupted`를 보는 주기. 보지 않으면 무한. (3) spawn 스레드 `await`: worker 풀의 progress 알림으로 즉시 깨어난다. (4) timer 대기 · `time.sleep`: 100 ms 단위. (5) panic unwind 중: sweep이 끝날 때까지(힙 크기에 비례).

### Q5. fuel 5에서 E11의 루프는 6줄, 재귀는 5줄을 찍었다. 각 검사점을 세어 설명하라. 같은 소스가 다른 빌드에서 다른 수를 찍을 수 있는가?

루프: `print(i)`가 인라인되어 `call_host`만 남으므로 반복당 검사점은 역방향 `jump` 하나다. 1번째 반복에서 print 후 검사점 통과(남은 fuel 4) … 5번째 통과 뒤 fuel 0, 6번째 반복의 print 후 6번째 검사점에서 `--fuel < 0`. 6줄. 재귀: `f`가 호출자에 한 단계 인라인되어 `call f`는 두 단계에 한 번이고, 인라인된 사본의 print만 `call to_print_string`(검사점)이다. main의 `to_print_string`(1번째, 0 출력), `call f(1)`(2번째), `f(1)` 안에서 1은 host 경로로 찍고 `to_print_string`(3번째, 2 출력), `call f(3)`(4번째), `f(3)` 안에서 3을 찍고 `to_print_string`(5번째, 4 출력), `call f(5)`(6번째)에서 멈춘다. 5줄. 줄 수가 5인 것은 검사점 다섯이 호출 다섯에 대응해서가 아니라 `to_print_string` 셋 + `call f` 둘이 우연히 그렇게 맞은 것이다. 다른 빌드에서는 다를 수 있다: 인라이너의 판단, core의 `print` 구현, lazy body 범위가 바이트코드를 바꾸면 검사점 수가 바뀐다.

### Q6. panic 뒤에 같은 VM을 다시 쓸 수 있는 근거를 세 가지 메커니즘으로 말하라.

(1) `freeHeapPages`가 스레드 힙의 모든 객체를 `fatal` 모드로 해제하고 `releaseFreePages`가 페이지를 돌려준다. 남는 힙 상태가 없다. (2) `VM.eval`이 `error.Panic` · `error.Interrupted`로 끝난 main 스레드의 스택을 `resetStack`으로 511슬롯으로 줄이고, 다음 eval의 `resetStop`이 interrupt를 지우고 fuel을 채운다. (3) panic 전에 `stopSpawnedThreads`가 worker를 멈춰 spawn 스레드가 해제된 힙에 쓰지 않게 하고, `runCleanups`가 호스트 자원을 정리한다. 남는 것은 컴파일 결과(청크, 타입, 함수)뿐이고, 그것은 다음 eval이 재사용한다. 예외는 `persist_main` 지역으로, panic과 함께 버려진다.

### Q7. `STATIC_ASSERT(sizeof(jumpTable) == (CodeEND + 1) * sizeof(void*))`가 지키는 것과 지키지 못하는 것은?

지키는 것: 표의 항목 수가 opcode 수와 같다. 지키지 못하는 것: 순서. 두 항목이 뒤바뀌어도 개수가 같으면 통과하고, 그 두 opcode는 서로의 핸들러로 dispatch된다. 지금은 사람이 순서를 맞추고 있다(144개 일치를 스크립트로 확인). X-macro 하나에서 enum과 표를 함께 생성하면 구조적으로 막을 수 있다.

### Q8. Go의 contiguous stack과 Cyber의 성장형 스택은 포인터 보정의 정보원이 어떻게 다른가? 그 차이가 결함 발견에 미친 영향은?

Go는 GC가 쓰는 stack map(각 safepoint에서 어느 슬롯이 포인터인가)을 스택 복사에도 쓴다. GC가 늘 그 표를 시험하므로 누락이 빨리 드러난다. Cyber의 `ptr_table`은 스택 이동에서만 쓰이고, 이동은 제자리 `resize`가 실패할 때만 일어난다. 그래서 누락이 "스택이 실제로 옮겨지는 깊이 + 그 지점의 특정 호출 종류(간접 호출, cancel pad, wasm32의 4바이트 포인터)"가 겹칠 때만 드러났고, F-10 · F-156 ~ F-159가 모두 별도 탐침으로 찾아졌다.

### Q9. F-208과 F-160은 서로 다른 계층의 결함이다. 공통된 설계 교훈을 하나로 말하라.

둘 다 "불변식을 구현 세부에서 추론했다"는 결함이다. F-208은 "모든 루프는 검사점을 지난다"를 "역방향 점프의 오프셋은 음수다"에서 추론했고 오프셋 0이 빠졌다. F-160은 "SIMD 경로는 스칼라 경로와 같은 값을 낸다"를 한 아키텍처(aarch64)의 테스트에서 추론했고 AVX2 asm이 빠졌다. 처방도 같은 꼴이다: 불변식을 의미 단위로 표현하고(back-edge 명령, 아키텍처별 벡터 크기를 모두 도는 테스트) 모든 경로가 그 단위를 지나게 한다.

## 10. 참고

논문 · 문서

- J. R. Bell, "Threaded Code", Communications of the ACM 16(6), 370 ~ 372, 1973.
- R. B. K. Dewar, "Indirect Threaded Code", Communications of the ACM 18(6), 1975.
- M. A. Ertl, D. Gregg, "The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level Parallelism 5, 1 ~ 25, 2003. https://jilp.org/vol5/v5paper12.pdf
- D. Gudeman, "Representing Type Information in Dynamically Typed Languages", TR 93-27, Department of Computer Science, University of Arizona, 1993-10. 2.6.1절 "Using IEEE NaN Codes". https://www.cs.arizona.edu/sites/default/files/TR93-27.pdf
- S. Peyton Jones, J. Launchbury, "Unboxed Values as First Class Citizens in a Non-Strict Functional Language", FPCA 1991.
- W. Dietz, P. Li, J. Regehr, V. Adve, "Understanding Integer Overflow in C/C++", ICSE 2012. https://users.cs.utah.edu/~regehr/papers/overflow12.pdf
- M. Feeley, "Polling Efficiently on Stock Hardware", FPCA 1993(Copenhagen).
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "The Implementation of Lua 5.0", Journal of Universal Computer Science 11(7), 2005.
- Rust RFC 560 "Integer overflow". https://rust-lang.github.io/rfcs/0560-integer-overflow.html Zig Language Reference의 "Integer Overflow". Swift 언어 문서의 overflow operators.
- Wasmtime 문서 "Interrupting Wasm Execution". https://docs.wasmtime.dev/examples-interrupting-wasm.html
- JEP 312 "Thread-Local Handshakes"(JDK 10). https://openjdk.org/jeps/312 (JEP 본문은 이 검증에서 열지 못했고, 구현 이슈 JDK-8189941과 A. Shipilëv, "JVM Anatomy Quark #22: Safepoint Polls"의 서술을 따랐다)
- CPython 3.14 What's New, "A new type of interpreter"(`--with-tail-call-interp`). https://docs.python.org/3.14/whatsnew/3.14.html
- Go 1.3 Release Notes(contiguous stacks, 2014) https://go.dev/doc/go1.3, Go 1.4 Release Notes(초기 스택 2048바이트) https://go.dev/doc/go1.4

저장소

- 결정: `docs/decisions/project_vm_interrupt.md`, `project_stack_limit.md`, `project_stack_ptr_patch.md`, `project_memory_limit.md`, `project_c_mem_funcs.md`, `project_capi_alloc_failure.md`, `project_compile_alloc_failure.md`, `project_vm_validate.md`, `project_int_overflow.md`, `project_string_index_simd.md`, `project_startup_compile_cost.md`, `project_os_cmd.md`, `project_schedule.md`, `project_direction.md`.
- 릴리스: `docs/releases/0.4.4.md`, `0.4.5.md`, `0.4.13.md`, `0.4.14.md`, `0.4.21.md`, `0.5.0.md`, `0.5.10.md`.
- 발견 표: [10-findings-register.md](10-findings-register.md)(F-03, F-05, F-09, F-10, F-11, F-31, F-40 ~ F-42, F-61 ~ F-63, F-82, F-156 ~ F-160, F-208, F-219, F-220, F-222).
- 관련 장: [04-bytecode-gen.md](04-bytecode-gen.md)(레지스터 할당, 인라이너, 점프 거리), [06-memory-ownership.md](06-memory-ownership.md)(힙 객체, retain · release, `@deinit`), [07-coroutines-concurrency.md](07-coroutines-concurrency.md)(generator · fiber 명령, cancel pad), [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md)(C API, `CL_AWAIT`, capability 제한).
