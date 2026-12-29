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

> 기준: 저장소 커밋 `adade453`(0.5.13, 2026-12-22). 소스 위치 `src/file:줄`은 모두 이 커밋 기준이다. 옛 판은
> `c2e4dbd0`(0.5.10) 기준이었다.
> 대상 소스: `src/vm.c`(인터프리터 루프, 2073줄), `src/vm.h`(C · Zig 공유 구조체와 opcode 표, 957줄), `src/vm.zig`(VM,
> eval 진입, C가 부르는 Zig 헬퍼, 1873줄), `src/thread.zig`(스레드, 스택 성장 · 상한 · 포인터 보정, panic unwind,
> 2000줄), `src/heap.zig` · `src/heap_value.zig`(sweep), `src/debug.zig`(pc → 소스 위치), `src/value.zig`,
> `src/runtime.zig`, `src/mem_account.zig`, `src/string.zig`(SIMD 검색), `src/lib.zig`(C API).
> 선행: [04-bytecode-gen.md](04-bytecode-gen.md)(트리 IR → MIR → 바이트코드, 레지스터 배정, 인라인). 힙 객체와
> ownership은 [06](06-memory-ownership.md), generator · fiber 명령은 [07](07-coroutines-concurrency.md), 임베딩 API
> 전반은 [08](08-embedding-builtins-tests.md).
> 실행 환경: Apple M1 Max, macOS(aarch64). `adade453`의 ReleaseSafe 빌드를 썼고 `--version`은
> `Cyber 0.5.13-DEV build-0-local`이다. 0.5.10과의 비교에는 `c2e4dbd0`의 ReleaseSafe 빌드를, 0.5.13 뒤 고친 것의
> 확인에는 `f3dd45bc` 빌드를 썼다. Linux(aarch64, musl 정적, Docker `alpine`) 바이너리로는 플랫폼 차이를 말하는 예제만
> 다시 돌렸다(E1 · E3 · E8 · E9, D-3, 8절 10번). 4절의 "예제로 보기"는 0.5.13 배포 바이너리(Linux x86_64 glibc)로
> 돌렸다. 거기 실은 덤프는 `nop32` 줄을 뺀 발췌에 `#` 주석을 더한 것이고, `exit=`가 없는 블록이 덤프다. 6절의 임베딩
> 실험은 작은 C 호스트에 `libcyber.a`를 링크했다. 이 라이브러리는 같은 커밋의
> `zig build lib -Doptimize=ReleaseSafe`(macOS)로 만들었다.
> 표기: [실행]은 0.5.13 macOS 바이너리로 돌려 출력을 확인했다는 뜻이고, Linux로도 돌린 것은 따로 적는다. [판독]은 소스만
> 읽고 실행하지 않았다는 뜻이다. [문서]는 저장소 결정 문서 · 릴리스 노트의 서술을 옮겼다는 뜻이다. 예제 파일은 저장소
> 밖(스크래치 디렉터리 `ex/05/`)에 두었고 본문에 소스를 실었다.

## 1. 한줄 요약

Cyber의 VM은 레지스터 기반 token-threaded 인터프리터(`execBytecode`, `src/vm.c:460`)다. 명령은 u16 단위의 가변 길이이고,
opcode 바이트로 jump table을 색인해 실행한다. 이 장의 요점은 세 가지다.

- 값에는 타입 태그가 없다. 값은 8바이트 슬롯 여러 개로 펼쳐지고, 그 해석은 정적 타입이 정한다.
- 부호 있는 정수 산술은 빌드 모드와 무관하게 넘치면 'Integer overflow.' panic이다.
- 신뢰할 수 없는 스크립트를 멈추는 수단은 interrupt, fuel, stack limit, memory limit의 넷이다. 넷 모두 한 가지 원칙을
  따른다. 핫 루프에는 분기 하나만 두고, 드문 일은 `RETURN(code)`로 루프를 빠져나가 Zig가 처리한다.

0.5.12가 코드 생성기를 MIR 경로로 통째로 바꿨어도 이 VM은 거의 그대로다. 0.5.10 뒤 더해진 명령은 `GLOBAL_ADDR` 하나이고,
바뀐 곳은 호스트 호출의 재진입과 종료 경로다.

## 2. 이 장이 다루는 설계 문제

### 2.1 정적 타입 언어의 인터프리터는 무엇이 다른가

동적 언어 VM(CPython, Lua, Wren)의 값은 스스로 타입을 안다. 명령은 다형적이다. 예를 들어 Lua의 `OP_ADD`는 두 피연산자의
태그를 보고 정수 덧셈, 부동소수 덧셈, 메타메서드 호출 가운데 하나를 고른다. 그래서 값은 "태그 + payload"로
표현하고(Lua의 `TValue`, CPython의 `PyObject*`, Wren의 NaN-boxed `Value`), 명령 하나의 비용에 태그 검사가 들어간다.

정적 타입 언어의 인터프리터는 이 축이 반대다. 타입은 컴파일 타임에 다 정해졌으므로 값에 태그를 실을 이유가 없다. 대신
명령이 타입별로 특수화된다(`Add`, `AddOvf ... bits`, `FADD`, `F32_ADD`, `CMP_STR`). 대가는 세 가지다.

1. 런타임이 "이 슬롯이 포인터인가"를 값에서 알 수 없다. 스택을 옮길 때 포인터를 고치는 일과 panic 때 힙을 정리하는 일은
   컴파일러가 만든 별도 표(`ptr_table` · `ptr_layouts`, 타입 ID)에 기댄다. 그 표가 불완전하면 메모리가 깨진다(F-10,
   F-156 ~ F-159, 4.7절).
2. 값이 슬롯 하나보다 클 수 있다(`str`은 3슬롯, `?int`는 2슬롯). 그래서 호출 규약과 이동 명령, 반환 명령이 크기별로
   늘어난다.
3. 좁은 정수(`i8` ~ `i32`)를 64비트 레지스터에 담을 때 위쪽 비트를 언제 정규화하는지가 규약이 된다. 이 규약을 어긴
   명령은 조용히 틀린 값을 낸다(F-82, 4.6절).

### 2.2 정수 overflow의 기본 의미

정수 overflow의 의미는 언어마다 다르다.

- C는 부호 있는 overflow를 UB로 둔다.
- Rust는 debug에서 panic하고 release에서 wrap한다.
- Swift는 항상 trap한다.
- Zig는 safety-checked illegal behavior로 둔다. Debug와 ReleaseSafe에서 panic한다.
- Python은 임의 정밀도로 문제 자체를 없앤다.

인터프리터에서 이 선택의 비용 구조는 네이티브 컴파일러와 다르다. dispatch 비용이 명령마다 이미 크므로 overflow 검사의
상대 비용이 작다. Cyber 0.5.0은 이 논거 위에서 "항상 검사"를 골랐다(4.6절).

### 2.3 신뢰할 수 없는 스크립트를 멈추는 수단

Cyber의 주 용도 가운데 하나는 LLM 에이전트가 쓴 스크립트를 호스트 프로세스 안에서 돌리는
것이다(`docs/decisions/project_direction.md` "용도"). 무한 루프, 폭주 재귀, 폭주 할당, 오래 막히는 호스트 호출이 모두
호스트를 멈추거나 죽일 수 있다. 각 언어 런타임은 이 문제를 다르게 풀었다.

| 런타임 | 실행 중단 수단 | 검사 위치 | 비고 |
|---|---|---|---|
| Lua 5.x | `lua_sethook(L, f, LUA_MASKCOUNT, n)` | n개 명령마다 hook 호출 | 호스트가 hook 안에서 `luaL_error` 등으로 끊는다 |
| Erlang BEAM | reduction budget | 함수 호출 · BIF 등에서 차감, 바닥나면 스케줄러가 선점 | 선점용이지 종료용이 아니다 |
| JVM(HotSpot) | safepoint | 메서드 반환과 루프 back-edge의 poll(C2는 counted loop의 poll을 생략하거나 loop strip mining으로 바깥 루프에만 둔다) | 전통적으로 전역 polling page 하나의 읽기 trap. JEP 312(Thread-Local Handshakes, JDK 10)가 poll 주소를 스레드별로 두어 스레드 하나만 세울 수 있게 했다(poll에 스레드 구조체 로드가 하나 늘어난다) |
| Wasmtime | fuel, epoch interruption | 둘 다 컴파일된 코드에 심은 검사. fuel은 실행한 Wasm 명령 수의 결정적 계수, epoch는 호스트가 올리는 전역 카운터와 deadline의 비교 | 공식 문서: fuel은 "completely deterministic"이고 overhead가 더 크며, epoch는 "relatively low overhead"지만 wall-time 기반이라 "non-deterministic". 검사 위치(함수 진입 · 루프 머리)는 이 문서에 없고 원문으로 확인하지 못함 |
| CPython | `PyErr_SetInterrupt`(SIGINT 도착을 흉내), eval breaker | eval loop가 함수 진입(`RESUME`)과 역방향 점프(`JUMP_BACKWARD`)에서 eval breaker를 확인(버전별 정확한 배치는 원문으로 확인하지 못함) | 멈춤은 `KeyboardInterrupt` 예외라 스크립트가 잡을 수 있다. 종료 보장 수단이 아니다 |
| Cyber 0.5.13 | `cl_vm_interrupt`, `cl_vm_set_fuel`, `cl_vm_set_stack_limit`, `cl_vm_set_memory_limit` | 역방향 `JUMP`(오프셋 <= 0), `CALL` 계열, `FIBER_RESUME`. 호스트 호출이 돌아온 직후에는 멈춤 요청만 본다(fuel은 줄이지 않음, 0.5.13). 스택 · 메모리는 성장 지점 | 멈춤은 panic과 같은 unwind, VM은 재사용 가능 |

### 2.4 같은 스크립트가 아키텍처마다 같은 값을 내는가

C로 쓴 인터프리터는 C의 UB를 그대로 물려받는다. `INT64_MIN / -1`은 x86_64 `idiv`에서 SIGFPE이고 arm64 `sdiv`에서는
조용히 감긴 값이다. 64 이상의 시프트와 범위 밖 float → int 변환도 C에서는 정의되지 않는다.

Cyber는 0.4.2 이후 이 가운데 나눗셈(F-220)과 float → int(F-222)를 정의된 panic으로 바꿨다. x86_64 AVX2 빌드에서만 틀리던
SIMD 바이트 검색(F-160)도 고쳤다. 시프트 횟수는 0.5.10까지 C의 UB 위에 있었고 0.5.11이 닫았다. 이제 횟수가 폭 이상이면
`<<` · `>>`는 0이다(O-22, 4.6절 · 8절 1번).

## 3. 이론적 배경과 계보

### 3.1 dispatch: threaded code에서 computed goto까지

threaded code(J. R. Bell, "Threaded Code", CACM 16(6), 1973)는 원래 PDP-11에서 쓰던 구조를 가리켰다. 명령 목록을
서브루틴 주소의 배열로 두고, 각 루틴이 다음 주소로 직접 뛰게 하는 구조다. 같은 시기 Forth 구현과 R. B. K. Dewar의
indirect threaded code(CACM 18(6), 1975)를 거치며 direct · indirect · token threading이라는 분류가 굳었다. token
threading은 명령 스트림에 주소 대신 표 색인을 두는 변형이다. C 인터프리터에서는 GCC의 labels-as-values 확장(`&&label`,
`goto *p`)이 threaded code 구조를 쓸 수 있게 했다. 이 장에서는 이것을 computed goto라 부른다.

M. A. Ertl과 D. Gregg("The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level
Parallelism 5, 2003)는 시뮬레이션과 측정으로 두 가지를 보였다. 첫째, 효율적인 인터프리터는 실행 명령의 3.2 ~ 13%를 간접
분기로 쓰고, 모의한 여러 구성에서 그 분기가 실행 시간의 절반 이상을 먹는다. 둘째, BTB 계열 예측기에서는 핸들러마다 자기
간접 분기를 둔 threaded dispatch가 `switch` 하나로 모이는 dispatch보다 예측 적중률이 높다.

이 결론은 2003년의 예측기에 대한 것이다. 간접 분기를 이력으로 예측하는 최근 프로세서(ITTAGE 계열)에서는 두 dispatch의
차이가 크게 줄었다는 후속 보고가 있다(Rohou · Swamy · Seznec, CGO 2015. 이 장에서 원문을 다시 확인하지는 못함). 그러므로
computed goto의 이득을 예측 적중률만으로 설명하면 과장이다.

Cyber는 그 가운데 token threading을 골랐다. 명령 스트림에는 opcode 바이트가 있고, 각 핸들러 끝의 `NEXT()`가
`goto *jumpTable[*(u8*)pc]`로 다음 핸들러를 표에서 찾는다(`src/vm.c:647`). 핸들러 주소를 명령 자체에 심는 direct
threading은 아니다. 같은 자리에 있는 다른 구현을 메커니즘 수준에서 비교하면 이렇다.

| 구현 | 명령 모델 | dispatch | 값 표현 |
|---|---|---|---|
| Cyber 0.5.13 | 레지스터(3-주소), u16 가변 길이, 145 opcode | computed goto, opcode 바이트 → `jumpTable`(token threading) | 태그 없는 8바이트 슬롯, 다중 슬롯 값 |
| Lua 5.4 | 레지스터, 32비트 고정 폭 | `switch`, GCC 계열이면 `ljumptab.h`의 jump table(computed goto) | 태그 + 값(`TValue`) |
| LuaJIT 2 인터프리터 | 레지스터, 32비트 고정 폭 | DynASM으로 쓴 어셈블리, 핸들러마다 다음 명령을 디코드하고 dispatch 표로 뛴다 | NaN-tagging |
| CPython 3.x | 스택, 16비트 코드 단위 | computed goto(`USE_COMPUTED_GOTOS`), 3.14부터 빌드 옵션 `--with-tail-call-interp`(Clang 19 이상의 `musttail` · `preserve_none`)로 핸들러 간 tail call | 객체 포인터 |
| Wren | 스택 | computed goto(`WREN_COMPUTED_GOTO`) | NaN-tagging(`WREN_NAN_TAGGING`) |

CPython 3.14의 tail-calling interpreter는 What's New의 표현으로 "tail calls between small C functions that implement
individual Python opcodes, rather than one large C `case` statement"이다. 핸들러가 작은 함수라서, 컴파일러가 거대한 함수
하나에서 레지스터 할당을 망치는 문제를 피한다. 이 기능은 opt-in이고 Clang 19 이상 · x86-64와 AArch64에서만 동작한다.
문서가 적은 이득은 pyperformance 기하 평균 3 ~ 5%(기준은 Clang 19로 빌드한 3.14)이고, PGO와 함께 쓸 것을 권한다.

Cyber의 `execBytecode`는 여전히 1600줄 남짓한 함수 하나다(`src/vm.c:460` ~ `2073`). `pc`와 `stack`을 `register` 지역
변수로 두어 컴파일러가 레지스터에 상주시키기를 기대한다(4.3절에서 어셈블리로 확인).

### 3.2 값 표현: tagging, NaN-boxing, unboxed slot

동적 타입 언어의 값 표현 기법은 D. Gudeman, "Representing Type Information in Dynamically Typed Languages"(University of
Arizona TR 93-27, 1993)가 정리했다. 이 보고서는 기법을 tagged word, partitioned word, object pointer, large wrapper,
typed location으로 분류한다.

NaN-boxing은 IEEE 754 NaN의 payload에 포인터 · 태그를 싣는 표현이다. 그 원형도 이 보고서에 있다. 2.6.1절 "Using IEEE NaN
Codes"가 float가 아닌 값을 NaN 부호에 싣는 방법을 적는다. 다만 그 절이 다루는 것은 32비트 single 워드(다른 타입에
24비트가 남는다)이고, 64비트 double의 quiet NaN에 48비트 포인터를 싣는 오늘의 형태는 아니다. 그 형태를 누가 처음
구현했는지는 확인하지 못했다. 지금은 LuaJIT, JavaScriptCore, SpiderMonkey, Wren 등이 쓰고, Cyber 0.3도
썼다(`docs/history/ownership_memory.md`).

unboxed value는 ML · Haskell 구현 문헌(Peyton Jones & Launchbury, "Unboxed Values as First Class Citizens in a
Non-Strict Functional Language", FPCA 1991)에서 "힙 박스 없이 기계 표현 그대로 다루는 값"을 가리켰다. Cyber 0.4 이후는
언어 전체가 정적 타입이 되면서 모든 값이 이 의미의 unboxed slot이 됐다. 태그는 값이 아니라 명령과 컴파일러의 표에 있다.
0.5.10까지 죽은 채 남아 있던 NaN-boxing 매크로와 주석은 0.5.11이 지웠다(4.4절).

### 3.3 정수 overflow: UB, trap, wrap, checked

C의 부호 있는 overflow는 UB다. W. Dietz, P. Li, J. Regehr, V. Adve("Understanding Integer Overflow in C/C++", ICSE
2012)는 동적 검사 도구 IOC로 실제 코드를 조사해 다음을 보였다.

- 의도된 wraparound가 통념보다 흔하다(SPEC CINT2000에서 200곳 이상).
- 우발적 overflow도 많다.
- 의도와 무관하게, 정의된 것과 UB인 것이 섞여 있다.
- UB에 기대던 프로그램이 컴파일러 최적화의 개선으로 실제로 깨졌다(SQLite, PostgreSQL, GCC, LLVM 등에서 UB overflow를
  찾아 보고).

언어들의 선택은 이렇다.

- Rust RFC 560(integer overflow)은 `+ - *`를 debug assertion이 켜진 빌드에서 panic, 꺼진 빌드에서 two's complement
  wrap으로 정했다. 이 wrap은 UB가 아니라 정의된 결과다. `INT_MIN / -1` · `INT_MIN % -1`은 빌드와 무관하게 panic으로
  두었다.
- Swift는 기본을 trap으로 하고 `&+`를 두었다.
- Zig는 safety-checked illegal behavior에 `+%` · `+|` · `@addWithOverflow`를 두었다.
- Cyber 0.5.0은 Swift · Zig 쪽의 "항상 검사"를 골랐다. 다만 탈출구를 연산자 대신 메서드(`wrapping_add`, `checked_add`)로
  두었고, raw 정수(`r8` ~ `r64`)는 감기게 했다(`docs/decisions/project_int_overflow.md` 결정 1 ~ 4).

### 3.4 선점과 polling: safepoint, reduction, fuel

M. Feeley("Polling Efficiently on Stock Hardware", FPCA 1993)는 interrupt 검사를 코드에 배치하는 방법으로 "balanced
polling"을 제안했다. 이 방법은 검사 사이 거리의 상한을 보장하면서도, 모든 프로시저 진입 · 반환에 검사를 넣는 call-return
polling보다 비용이 낮다. 초록의 수치로는 call-return polling의 overhead가 보통 70%, 많게는 400% 넘게 더 크다. JVM의
safepoint poll, BEAM의 reduction 차감, Wasmtime의 fuel과 epoch가 같은 문제의 다른 답이다.

Cyber는 Feeley의 분류로 보면 "루프 back-edge + 호출"에 검사를 두는 단순 배치다. 한 검사점에서 `interrupt` 플래그 읽기와
`fuel` 감소를 한 조건식으로 합쳤다(`src/vm.c:395`).

단위도 다르다. Wasmtime의 fuel은 실행한 Wasm 명령 수에 대응하지만 Cyber의 fuel은 통과한 검사점 수다. 검사점 사이의
명령이 몇 개든 1만 줄어든다. 그래서 Cyber의 fuel은 일의 양이 아니라 back-edge와 호출의 횟수를 잰다. 따라서 바이트코드
생성기의 결정(인라인)에 따라 같은 소스의 소비량이 달라진다(4.9절).

### 3.5 스택: segmented에서 contiguous로

Go는 1.3(2014-06)에서 goroutine 스택을 segmented 모델에서 contiguous 모델로 바꿨다. contiguous 모델은 스택이 넘치면 두
배 영역으로 복사하고 스택 안 포인터를 고친다. 런타임을 Go로 옮긴 1.4(2014-12)에서는 초기 스택을 8192바이트에서
2048바이트로 줄였다. 복사 방식은 계산이 segment 경계를 반복해 넘나드는 "hot split" 문제를 없앤다. 대신 스택 안을
가리키는 포인터를 모두 찾아 고쳐야 한다. Go는 컴파일러가 만든 stack map으로 이것을 한다.

Cyber도 같은 길이다. 성장형 연속 스택을 1.5배로 키우고, 바이트코드 생성기가 호출 지점마다 남긴 포인터
레이아웃(`ptr_table`)으로 포인터를 고친다. 스택을 옮긴 뒤 포인터나 값이 잘못되던 결함 F-10 · F-156 ~ F-159는 그 표에
빠지거나 틀린 것이 있거나, 표로 포인터를 고치는 코드가 틀린 경우였다(4.7절).

### 3.6 panic: unwind도 abort도 아닌 sweep

Rust의 panic은 기본으로 unwind해서 각 프레임의 소멸자를 돌리고, `panic=abort`는 프로세스를 끝낸다. Go의 panic은 defer를
돌리며 unwind하고 `recover`로 잡을 수 있다. Cyber의 panic은 복구 대상이 아니라 eval 단위의 중단이다. 복구 가능한 실패는
`!T`로 다룬다. panic이 나면 스택 프레임의 소멸자를 돌리지 않은 채 스레드 힙을 통째로 sweep한다(4.8절). 반대로 fiber
취소(cancel)는 cancel pad를 통해 소멸자를 돌린다(07장). 이 비대칭이 설계 포인트다.

## 4. Cyber의 메커니즘

### 4.1 eval에서 `execBytecode`까지

```
cl_vm_eval (lib.zig)            CLI도 같은 길: main.zig → cl_vm_eval_path
  └ VM.eval (src/vm.zig:795)
      ├ compiler.compile(...)                    01 ~ 04장. 0.5.10부터 core · std 본문은 닿을 때만 sema · 생성
      ├ VM.exec_bytecode (src/vm.zig:903)
          ├ prepEval (src/vm.zig:888)            pc = main 시작, main 프레임 크기만큼 스택 확보
          ├ main_thread.resetStop()              interrupt 지움, fuel = fuel_limit 또는 INT64_MAX (src/thread.zig:948)
          └ Thread.exec_auto (src/thread.zig:959)
                while (true) {
                    res = execBytecode(t)                   src/vm.c:460
                    RES_SUCCESS        → break
                    RES_AWAIT          → error.Await        호스트 future 대기, CL_AWAIT로 eval 밖으로
                    RES_STACK_OVERFLOW → growStackAuto(); continue    확장 요청이지 오류가 아니다
                    RES_INTERRUPT      → handleStop           'Interrupted.' 또는 'Out of fuel.'
                    RES_PANIC/UNKNOWN  → handleExecResult → handleInterrupt → thread.panic
                }
      ├ 끝까지 돌았으면 finishExec (src/vm.zig:653) → checkCycles (:709)   남은 힙 객체가 있으면 'Reference cycle: ...' panic(0.5.9, 06장)
      └ panic · 중단으로 끝났으면 failExec (src/vm.zig:743)가 main 스택을 처음 크기 511슬롯으로 줄인다(:755)
```

`ResultCode`(`src/vm.h:865`)는 0.4.2와 같은 여섯 개다(`RES_SUCCESS`, `RES_AWAIT`, `RES_PANIC`, `RES_STACK_OVERFLOW`,
`RES_UNKNOWN`, `RES_INTERRUPT`). 달라진 것은 의미다. `RES_AWAIT`는 0.4.8부터 호스트 future를 기다리며 eval을
중단(`CL_AWAIT`)하는 실제 경로가 됐다. 인터프리터의 할당 실패는 전에 `RES_UNKNOWN`으로 샜지만, 0.4.5부터 `allocFailed`를
거쳐 'OutOfMemory' panic이 된다(`docs/decisions/project_memory_limit.md` 결정 2). [판독]

핵심 구조는 0.4.2와 같다. `execBytecode`는 프로그램이 끝나거나 Zig가 처리할 일이 생길 때까지 도는 함수다. 드문 일(스택
확장, panic, 중단, 대기)이 생기면 `RETURN(code)`로 루프를 떠나 `exec_auto`로 돌아온다. `exec_auto`가 처리한 뒤 같은
`pc`/`fp`로 다시 들어가는 것은 스택 확장뿐이다. panic과 중단은 unwind한 뒤 오류로 끝난다. 대기는 `error.Await`로 나가고,
호스트가 resume할 때 이어진다. `exec_auto`의 주석이 이유를 적는다: "To reduce the amount of code inlined in the hot
loop, handle StackOverflow at the top and resume execution."(`src/thread.zig:957`)

### 4.2 Zig와 C의 경계: padding과 comptime 검사

인터프리터 루프는 C이고 나머지 런타임은 Zig다. C가 읽는 `Thread`(pc, fp, stack_end, fuel, interrupt …)는 Zig `Thread`
구조체 안의 `c: ThreadC`(extern struct) 필드다. 바깥 Zig 구조체는 필드 순서가 자유이고 C가 모르는
타입(`std.mem.Allocator`, `std.ArrayList`)을 담으므로, C 쪽은 앞부분을 padding으로 건너뛴다.

```c
// src/vm.h:840
typedef struct ZThread {
#if !defined(__wasm__)
    u8 padding[16];
#endif
    Thread c;
    ZHeap heap;
} ZThread;
```

`ZHeap`(`src/vm.h:771`)과 `ZVM`(`src/vm.h:850`)의 padding은 빌드 모드마다 다르다. runtime safety가 켜진 빌드와 꺼진
빌드에서 `ZHeap`은 120/96바이트, `ZVM`은 104/88바이트(wasm은 16)다. runtime safety가 켜지면 모든 `std.ArrayList` ·
`std.HashMapUnmanaged`에 pointer-stability lock(`usize`)이 붙고 Zig가 필드를 재배치하기 때문이다.

오프셋은 세 곳의 `comptime` 블록이 검사한다. 어긋나면 양쪽 오프셋을 찍는 컴파일 오류가 된다(`src/thread.zig:366`,
`src/heap.zig:1911`, `src/vm.zig:1066`). 이 검사는 바깥 구조체 안의 `c` 위치만 본다. `ThreadC`와 C `Thread`의 필드별
오프셋은 lib 테스트 "thread internals."가 비교한다.

0.4.2 이후 `Thread`에 `stack_limit`(0.4.4), `host_alloc_failed`(0.4.23), `cur_fiber` · `fibers` · `host_depth`(0.4.7
이후, fiber)가 들어왔다. 모두 `c` 안이라 padding은 바뀌지 않았다. 0.5.11 ~ 0.5.13에 더해진 `id`(스레드 번호,
`GLOBAL_ADDR`이 본다)와 C 콜백용 필드도 같다. C 쪽에는 0.5.13에 스레드 지역 변수 `cur_thread`(`src/vm.h:848`)가 하나 더
생겼다. C가 부른 콜백의 연결 코드가 이 변수로 현재 스레드를 찾는다. [판독]

비용 측면에서 이 경계는 어셈블리까지 이어진다. 4.9절의 `JUMP` 핸들러는 `t` 기준 오프셋 128(`fuel`)과 144(`interrupt`)를
읽는다. 이것은 16바이트 padding에 `Thread` 안의 오프셋을 더한 값이다.

### 4.3 dispatch 루프

```c
// src/vm.c:645
STATIC_ASSERT(sizeof(jumpTable) == (CodeEND + 1) * sizeof(void*), JUMP_TABLE_INCOMPLETE);
#define CASE(op) Code_##op
#define NEXT() \
    do { \
        PRE_TRACE(); \
        goto *jumpTable[*(u8*)pc]; \
    } while (false)
...
// src/vm.c:662
register Inst* pc;
register Value* stack;
pc = t->c.pc;
stack = t->c.fp;
```

- `Inst`는 `uint16_t`, `Value`는 `uint64_t`다(`src/vm.h:283`, `284`). 명령의 첫 u16 하위 바이트가 opcode이고 피연산자는
  모두 u16 단위로 이어진다. 64비트 즉시값은 `READ_U64`가 4단위를 조립한다(`src/vm.c:463`). 함수 주소는
  48비트(`READ_U48`)로 명령에 직접 박힌다. 사용자 공간 주소가 48비트에 든다고 가정한 것이다.
- opcode는 145개다(`CodeEND` 포함, `src/vm.h:71` ~ `240`. 0.4.2는 132, 0.5.10은 144). 0.4.2 뒤 새로 생긴 것은 overflow
  검사(`AddOvf` · `SubOvf` · `MulOvf` · `AddI16Ovf` · `NegOvf`, 0.5.0), `ASR`(0.4.5), fiber(`FIBER_RESUME` · `SUSPEND` ·
  `FIBER_END`, 0.4.7), `CHK_ERR_SET`(0.5.7), `and_64` 등이다. 0.5.10 뒤로는 `GLOBAL_ADDR` 하나다(0.5.11, 4.14절).

  0.5.12의 MIR 도입은 명령 집합을 바꾸지 않았다. 0.5.10과 0.5.13 두 커밋의 enum을 `diff`하면 더해진 줄이
  `CodeGLOBAL_ADDR` 하나이고, superinstruction도 늘지 않았다. 코드 생성기가 같은 명령을 다른 순서 · 다른 레지스터로 낼
  뿐이다(04장).

  `jumpTable`의 주석 처리되지 않은 `JENTRY` 145개와 enum `Code*` 145개가 같은 순서임을 스크립트로 확인했다.
  `STATIC_ASSERT`는 개수만 보고 순서는 보지 않는다. [실행: `diff`]
- `-DCGOTO=1`은 `build.zig:695`가 항상 넘긴다. `switch` 대체 경로는 여전히 컴파일되지 않는다. `-DCGOTO=0`으로 문법
  검사하면 `src/vm.c:679:9: error: expected ';' after goto statement`가 나온다. `NEXT()`의 `goto beginSwitch` 뒤에
  세미콜론이 빠졌기 때문이다(`src/vm.c:658`). computed goto를 지원하지 않는 컴파일러(MSVC)로는 빌드할 수 없다는
  뜻이다(S-1, 열림). [실행: `zig cc -fsyntax-only`]

`-O2 -DCGOTO=1`로 `vm.c`의 어셈블리를 뽑아 보면(aarch64, `zig cc -S`) `execBytecode` 안의 간접 분기 `br xN`이 153개다.
jump table 항목(145)과 거의 같은 수이고, 핸들러마다 자기 dispatch가 있다는 뜻이다.
x86_64(`-target x86_64-linux-gnu`)에서는 `jmpq *`이 141개다. 컴파일러가 일부 꼬리를 합쳤다.

컴파일러가 tail merge로 dispatch를 한 점에 모으면 computed goto의 이점이 사라진다. 그래서 Ertl & Gregg가 말한 "핸들러별
간접 분기"가 실제로 유지되는지는 이런 식으로 빌드마다 확인해야 한다. [실행: 어셈블리 생성]

산술 핸들러는 매크로가 찍는다(`INTEGER_BINOP` `src/vm.c:408`, `UINT_BINOP` `:417`, `INT_OVF_BINOP` `:341`). 명령은
누산기(accumulator) 없는 3-주소 형태이고, 이것이 V8 Ignition(레지스터 + 누산기)과의 구조적 차이다.

문맥(`pc`, `fp`)을 Thread에 되써 주는 곳은 `RETURN(code)`(`src/vm.c:384`), `CALL_HOST`, `AWAIT`, fiber
전환(`FIBER_SWITCH_OUT`, `src/vm.c:370`)뿐이다. 나머지 명령은 상태를 메모리에 쓰지 않는다. 그래서 Zig
헬퍼(`zAllocClosure` 등) 안에서 `t->c.pc`는 낡은 값일 수 있다. trace 빌드만 `PRE_TRACE()`로 매 명령 `trace_pc`를
저장한다.

반대 방향도 0.5.13에 생겼다. `CALL_HOST`는 호스트 함수가 돌아오면 `stack`을 `t->c.stack_ptr + fp_off`로 다시
계산한다(`src/vm.c:1017` ~ `1019`). 호스트 함수가 부른 C 콜백이 VM을 다시 돌려 스택을 옮길 수 있기 때문이다(N-77,
4.7절).

### 4.4 값 표현과 NaN-boxing 잔재

0.4 이후 값은 태그 없는 8바이트 슬롯이고, 큰 값은 여러 슬롯에 펼친다. `str`은 `{buf, ptr, len}` 3슬롯(`buf == NULL`이면
정적 문자열), `?int`는 `{tag, value}` 2슬롯, trait 값은 `{vtable 번호, impl 포인터}` 2슬롯이다. 이동 명령은 크기별로
`MOV`, `MOV_2/3/4`, `MOV_N`이 있고, 반환 명령도 `RET_0`, `RET`, `RET_N`으로 나뉜다.

0.4.2 장과 0.5.10 판이 꼽은 NaN-boxing 잔재는 0.5.11(`dfbb595d`, 2026-12-06)이 지웠다. [실행: `rg`로 0.5.13 소스에서 0건
확인]

- 0.5.10까지: `src/vm.h`에 `SIGN_BIT`, `TAGGED_VALUE_MASK`, `BOOLEAN_MASK`, `ERROR_MASK`, `VALUE_BOX_PTR`,
  `VALUE_INTERRUPT`, `VALUE_IS_FLOAT`, `VALUE_IS_BOOLEAN` 등이 쓰이지 않은 채 남아 있었고, `VALUE_IS_CLOSURE`는 없는
  필드 `vm->c.typesPtr`를 참조했다. `src/value.zig`의 doc comment는 `Value`를 "NaN tagging over a f64 value."라고
  설명했고, 같은 파일의 `bothFloats` · `getPrimitiveTypeId` · `isFloatOrPointer`는 정의되지 않은 메서드 `isFloat`를
  불렀다. `src/runtime.zig`의 `prepThrowError`도 VM에 없는 `c.c.curFiber`를 참조했다. 그래도 빌드는 깨지지 않았다. Zig의
  lazy analysis가 아무도 부르지 않는 함수를 분석하지 않기 때문이다.
- 0.5.13: `vm.h`의 값 매크로는 `VALUE_FLOAT` · `VALUE_CALLINFO` · `VALUE_AS_HEAPOBJECT` · `VALUE_AS_INTEGER` 등 쓰이는
  것만 남았다(`src/vm.h:45` ~ `58`). `src/value.zig:35`의 doc comment는 "One untagged 8-byte VM stack slot. The static
  type says what the bits are ..."이고 `Value`는 `extern union { val: u64, ptr, ... }`(`:37`)다. 위의 죽은 함수와
  `prepThrowError`, `vm.c`의 `SAVE_STATE` · `RESTORE_STATE`도 없다(`docs/releases/0.5.11.md`의 "죽은 코드").

정적 타입이므로 태그를 지운다는 결정 자체는 0.4 초(2024-07 `Slot` 커밋, `docs/history/ownership_memory.md`)에 끝났다.
청소는 그보다 2년 넘게 늦었다. 이 잔재를 적은 8.1절의 D-2는 닫혔다.

### 4.5 프레임과 호출 규약

프레임 한 개는 다음 순서의 슬롯으로 이루어진다(슬롯 번호 = 덤프의 `%N`).

```
 %0 .. %(r-1)    반환 슬롯 r개(ret_size). str이면 3, void면 0
 %r              callinfo (call_inst_off, 프레임 종류 vm/host/init/gen)
 %r+1            반환 주소(호출자의 다음 pc)
 %r+2            이전 fp
 %r+3            callee 슬롯(클로저 · trait 객체 · 함수 값)      CALLEE_START 3   (src/vm.h:69)
 %r+4 ..         인자                                           CALL_ARG_START 4 (src/vm.h:66)
 ..  frame-1     지역 · 임시
```

[실행] `a1_call.cy`의 덤프(`cyber compile a1_call.cy`)다. 0.5.10 판의 덤프와 명령 · 레지스터가 모두 같고 주소만 50
앞당겨졌다. 앞에 놓이는 코드가 줄었기 때문이다.

```
fn sum(n int) -> int:
    if n == 0:
        return 0
    return n + sum(n - 1)
print(sum(3))
```

```
--0 `fn sum`
0:166 .chk_stk: ret=1, frame=15
0:169 .const_16s: %7 = 0
0:172 .cmp: %6 = (%5 == %7)
0:176 .jump_f: if (!%6) jmp @183
0:179 .const_16s: %0 = 0
0:182 .ret:
0:183 .const_16s: %8 = 1
0:186 .sub_ovf: %7 = %5 - %8 i64
0:191 .const_16s: %9 = 0
0:194 .cmp: %8 = (%7 == %9)
0:198 .jump_f: if (!%8) jmp @206
0:201 .const_16s: %6 = 0
0:204 .jump: jmp @224
0:206 .const_16s: %14 = 1
0:209 .sub_ovf: %13 = %7 - %14 i64
0:214 .call: %8 = a1_call.sum(%13..%14) 0
0:219 .add_ovf: %6 = %7 + %8 i64
0:224 .add_ovf: %0 = %5 + %6 i64
0:229 .ret:
0:230 .ret:
0:231 .nop32:
```

끝의 닿지 않는 `ret`과 `nop32`는 0.5.10의 덤프에도 있었다(옛 판이 잘라 실었다). `nop32`는 함수마다 하나씩 붙어 debug
정보를 찾는 함수 번호를 담는다(`src/bc_emit.zig:1092`).

이 덤프에서 세 가지를 읽는다.

1. 04장의 인라이너가 재귀를 한 단계 펼쳤다(`n - 1`과 `== 0` 비교가 두 번). 그래서 실제 `call`은 두 단계에 한 번이다.
2. `call: %8 = sum(%13..%14)`의 base는 9다. 결과 목적지는 `base - ret_size = 8`이고 인자는 `base + 4 = 13`이다. 호출자가
   인자를 callee가 기대하는 자리에 미리 만들어 두므로 인자 복사가 없다.
3. `-`와 `+`가 0.4.2의 `sub` · `add`가 아니라 `sub_ovf` · `add_ovf ... i64`다(4.6절).

호출은 세 명령이 나눠 한다. [판독]

```c
// src/vm.c:986  CALL
CHECKPOINT();
u16 base = pc[1];
uintptr_t ret_fp = (uintptr_t)stack;
stack += base;
stack[0] = VALUE_CALLINFO(false, CALL_INST_LEN, 0);
stack[1] = (uintptr_t)(pc + CALL_INST_LEN);
stack[2] = ret_fp;
pc = (Inst*)READ_U48(2);

// src/vm.c:971  CHK_STK (callee의 첫 명령)
stack -= ret_size;                       // fp를 반환 슬롯 앞으로. 스택 워커가 fp + ret_size로 callinfo를 찾는다
if (stack + frame_size >= t->c.stack_end) RETURN(RES_STACK_OVERFLOW);

// src/vm.c:1072  RET (ret_size == 1)
pc = (Inst*)stack[2];
stack = (Value*)stack[3];
```

호출자 프레임과 callee 프레임은 겹친다. 호출자의 `%8`이 callee의 `%0`(반환 슬롯)이고 호출자의 `%13`이 callee의
`%5`(인자)다. `RET`은 반환값을 복사하지도 슬롯을 정리하지도 않는다.

`CHK_STK`는 반환 슬롯을 0으로 초기화하지 않는다. 이유는 주석이 적는다: "Don't zero the ret memory since the parameters
may depend on it. e.g. a = foo(&a)"(`src/vm.c:977`). `CALL`은 callee의 `CHK_STK`보다 먼저 `stack[0..2]`를 쓰는데, 그 세
슬롯이 호출자 프레임 안이므로 안전하다.

0.5.12부터 호출의 프레임(반환 슬롯, callinfo와 callee 슬롯 넷, 인자)은 MIR 코드 생성기가 호출자의 지역 변수 위에
잡는다(`FrameShape`, `src/mir_bc.zig:349`, `frameShape` `:1184`의 `args_off = slot_size + 4 + extra`). 0.5.10까지는 트리
IR을 걷던 `bc_gen.zig`가 `reg_end += 4`로 같은 자리를 잡았다. 규약은 같고 잡는 쪽만 바뀌었다(04장).

`CALL_HOST`(`src/vm.c:998`)는 같은 레이아웃에 host callinfo를 쓰고 Zig 함수(`HostFn = uint8_t (*)(ZThread*)`,
`src/vm.h:907`)를 부른다. 인자와 반환값은 C 인자가 아니라 스택 슬롯으로 주고받는다. `t->c.pc = NULL`이 "호스트 프레임"의
표시다.

0.4.2 이후 이 핸들러가 커졌다. 다음 세 가지를 처리하는 코드가 들어왔다.

- 값 생성 C API의 할당 실패(`host_alloc_failed` → `zHostCallResult`)
- 호스트가 eval을 멈추는 `RET_AWAIT`
- fiber를 멈추는 `RET_FIBER_AWAIT`(`FIBER_SWITCH_OUT`)

0.5.13에 둘이 더 붙었다(`391697a3`, N-77 · N-108). 하나는 호스트 함수가 돌아오면 `stack`을 스택 시작 기준 오프셋으로
다시 계산하는 것이다(`src/vm.c:1017` ~ `1019`). 다른 하나는 결과를 쓰기 전에 멈춤 요청을 보는 것이다(`src/vm.c:1047`의
`*interrupt || t->c.fuel < 0`). 호스트 함수가 C 콜백으로 VM을 다시 돌린 사이에 `cl_vm_interrupt`나 fuel 소진, main의
panic이 올 수 있고, 이 검사가 그것을 받는다.

`CALL_HOST`에는 여전히 `CHECKPOINT()`가 없다. 결과를 쓰기 전의 검사는 fuel을 줄이지 않고 이미 음수가 됐는지만 본다.
호스트 함수 안에서 막힌 실행은 VM이 끊지 못한다. 호스트 함수가 스스로 `cl_thread_interrupted(t)`를 봐야 한다(4.9절).

0.4.2 장의 결함 FN_HOST(F-11)는 고쳐졌다. 호스트 함수를 값으로 부르면 segfault하던 결함이다. 지금은
`stack[pc[1]] = addr | ((u64)1 << 63)`이다(`src/vm.c:1989`, 2026-11-06 `dfaab96a`). [실행] `c3_fnhost.cy`(`use math` ·
`g := math.sqrt` · `print(g(16.0))`)는 `4.0`이다.

### 4.6 정수 산술과 overflow

0.5.0(2026-11-26 `b38209a3`)부터 부호 있는 정수(`int` = `i64`, `i32`, `i16`, `i8`)의 `+ - * **`, 단항 `-`, `/`는 결과가
타입에 들어가지 않으면 'Integer overflow.' panic이다. 빌드 모드와 무관하다(VM은 한 가지다). [문서:
`project_int_overflow.md`]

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

설계의 요점은 bits 피연산자다. 좁은 정수의 레지스터 위쪽 비트는 정의되지 않는 것이 VM의 규약이다. `sextBits`의 주석이
그것을 적는다: "The bits above are undefined in a narrow int register."(`src/vm.c:301`). 0.5.10까지 이 규약을 적던
`VALUE_AS_UINTEGER` 매크로와 주석은 죽은 코드 정리 때 지워졌다. 이 규약 때문에 검사 명령은 먼저 자기 폭으로 부호
확장하고, 64비트 `__builtin_*_overflow`와 폭 검사(`fitsBits`)를 둘 다 한다.

0.4.x의 `IDIV` · `IMOD` · `LSR`은 같은 규약을 어겼다. `i8(-8) / i8(2)`가 `124`이던 결함 F-82다. 0.4.5에서 코드 생성기가
연산 앞에 `sext` · `zext`를 넣는 식으로 고쳤다. 그 자리는 0.5.10까지 `bc_gen.zig`의 `gen_width_binop`이었고, 0.5.12부터
MIR 코드 생성기의 `widthBin`과 `.idiv` 분기다(`src/mir_bc.zig:1950` ~ `1962`). `.idiv` 분기는 폭이 64 미만이면 두
피연산자에 `push_sext`를 낸 뒤 `idiv ... bits`를 낸다. 0.5.0의 검사 명령은 확장을 명령 안으로 넣은 것이다.

나머지 정수 명령의 의미(0.5.13). [판독, 아래 실험으로 실행 확인]

| 연산 | 핸들러 | 의미 |
|---|---|---|
| `int` `+ - *` | `AddOvf` · `SubOvf` · `MulOvf` `src/vm.c:1867` ~ `1875`, 상수 덧셈은 `AddI16Ovf`(`:1876`) | 넘치면 panic |
| 단항 `-` | `NegOvf` `src/vm.c:1889` | `-int.min`은 panic |
| `/` | `IDIV` `src/vm.c:1804`, bits 피연산자 | 0이면 'Division by zero.', `right == -1`이면 `-left`가 폭에 드는지 검사. C의 `INT64_MIN / -1`을 피한다(F-220) |
| `%` | `IMOD` `src/vm.c:1845` | `right == -1`이면 언제나 0(Rust는 `MIN % -1`만 panic이고 그 밖의 `x % -1`은 0, Zig `@rem`은 0) |
| `**` | `Pow`, `ipow` `src/vm.c:274` | 곱마다 `__builtin_mul_overflow` |
| raw `r8` ~ `r64`의 `+ - *` | `Add` · `Sub` · `MUL`(u64) | 감긴다 |
| `<<`, `>>` | `LSL` · `LSR` `src/vm.c:1750`, `1755` | 횟수가 63을 넘으면 0(`right > 63 ? 0 : left << right`, 0.5.11, O-22). 음수 횟수는 부호 없는 큰 횟수로 읽혀 역시 0. `>>`는 부호 있는 정수에도 논리 시프트. 산술 시프트는 메서드 `asr`(`ASR` `src/vm.c:1760`, 0.4.5)이고 횟수가 폭을 넘으면 부호만 남는다(`-1` 또는 `0`). 0.5.10까지는 횟수를 `right & 0xff`로만 자르고 C 시프트에 넘겨 64 ~ 255가 C의 UB였다 |
| `int(float)` | `F2I` `src/vm.c:1917` | NaN · `[-2^63, 2^63)` 밖은 'The float is NaN or out of the range of `int`.' panic(F-222) |

비용은 이렇다. `s += 1` 한 문장이 4단위(`add_i16`)에서 5단위(`add_i16_ovf`)가 됐다(`project_int_overflow.md` "구현").
어셈블리로 보면 aarch64 `AddOvf` 핸들러에는 피연산자 로드 뒤 `lsl` · `asr` 쌍 두 번(부호 확장), `adds` + `b.vc`(64비트
넘침), `fitsBits`의 비교 두 번이 더해진다. 0.4.2의 `Add` 핸들러는 로드 둘 · `add` · 저장 · dispatch였으므로 십여 명령이
는 셈이다.

그래도 본문 시간은 0.4.3 → 0.5.10에서 그대로다(`project_startup_compile_cost.md`의 본문 시간 표: fib 19.3 → 20.4 ms, for
27.0 → 27.8 ms, M1 Max). dispatch와 메모리 접근이 지배적인 인터프리터에서 검사 비용이 상대적으로 작다는 2.2절의 논거가
측정으로 뒷받침되는 셈이다. 다만 fib의 0.4.3 → 0.5.0 사이 +1.2 ms(약 6%)가 검사 명령 때문인지는 가르지 않았다. [문서]

컴파일 타임 평가(`cte`)도 같은 결과를 낸다. 넘치는 상수 식은 'Integer overflow.' 컴파일 오류이고(실험 E4), 폭 이상의
시프트도 런타임과 같은 0이다(8절 1번의 `o22_shift.cy`).

0.5.10의 매뉴얼은 이 자리에 "an integer wraps at its width"라고 적었다. 0.5.0 이전 서술이 남아 있던 것이다(발견 D-1).
0.5.11이 이것을 고쳤다. 지금 매뉴얼(`docs/docs.md:7213`)은 "a signed integer that overflows is the compile error
'Integer overflow.', a raw integer (`byte`, `r16`, ...) wraps at its width, ... a shift of the width or more gives
`0`"라고 적는다.

#### 예제로 보기: 감김이 의도일 때 쓰는 세 가지 꼴

해시는 감기는 산술에 기대는 대표적인 코드다. raw 정수, `wrapping_*`, 그냥 `int`로 쓴 해시를 나란히 돌린다.

```cy
-- x05_hash.cy
fn fnv_raw(s str) -> r64:
    h := r64(0xcbf29ce484222325)
    for 0..s.len() |i|:
        h ~= r64(s[i])
        h *= r64(0x100000001b3)
    return h

fn poly_wrap(s str) -> int:
    h := 7
    for 0..s.len() |i|:
        h = h.wrapping_mul(31).wrapping_add(int(s[i]))
    return h

fn poly(s str) -> int:
    h := 7
    for 0..s.len() |i|:
        h = h * 31 + int(s[i])
    return h

print(fnv_raw('hello'))
print(poly_wrap('hello, world!'))
print(poly('hello'))
print(poly('hello, world!'))
```

```
0xa430d84680aabd0b
-2756936021711904914
299566379
panic: Integer overflow.

x05_hash.cy:18:13 poly:
        h = h * 31 + int(s[i])
            ^
x05_hash.cy:24:7 main:
print(poly('hello, world!'))
      ^
exit=1
```

| 함수 | 곱셈 명령 | 긴 입력에서 |
|---|---|---|
| `fnv_raw` | `mul`(u64) | 감긴다. 결과 `0xa430d84680aabd0b`는 `hello`의 FNV-1a 64비트 값이다 |
| `poly_wrap` | 인라인된 `wrapping_mul`의 `mul` | 감긴다. 같은 식을 mod 2^64로 계산한 뒤 부호 있는 64비트로 읽은 값과 같다(Python으로 대조) |
| `poly` | `mul_ovf` | panic |

- `poly`가 짧은 입력에서 맞는 값을 내고 긴 입력에서만 멈춘다는 점이 검사의 성격을 보여 준다. 타입은 통과하고, 실패는
  데이터에 달려 있다. 감기는 언어에서는 같은 자리가 조용히 다른 값을 낸다. 그 값이 의도(해시)인지 버그(합계)인지 실행
  시스템은 모르므로, Cyber는 버그 쪽을 기본으로 놓고 의도를 타입이나 메서드 이름으로 적게 한다.
- 트레이스의 열이 `h * 31`의 시작(18:13)을 가리킨다. 넘친 것이 곱셈이지 뒤의 `+`가 아니라는 뜻이다. 검사 명령마다 디버그
  심볼이 있어(`pushFCode`) 한 줄에 연산이 여럿이어도 구분된다.
- 넘침이 입력 오류라면 셋째 길로 `checked_mul(31) ?else ...`가 있다(E1의 `checked_add`). panic은 잡을 수 없으므로,
  신뢰할 수 없는 수를 다루는 코드에서 `*` 뒤에 복구를 붙이는 방법은 없다.

### 4.7 스택: 성장, 상한, 포인터 보정

스레드 스택은 `Value[]` 하나이고 511슬롯(약 4 KB, `InitStackLen`, `src/thread.zig:39`)에서 시작한다. `CHK_STK`(또는
generator 재개 `GEN_NEXT` · `GEN_END`)가 `RES_STACK_OVERFLOW`를 내면 `growStackAuto`(`src/thread.zig:1412`)가 스택을
1.5배로 키운다. 한 번에 늘리는 양은 최소 16슬롯이다. fiber의 스택은 64슬롯(512 B, `InitFiberStackLen`,
`src/thread.zig:42`)에서 시작해 같은 규칙으로 커진다. 인자가 많으면 처음부터 그만큼 더 크다(`:589`).

스택에는 상한이 있다(0.4.4, `f03cf24c`, F-40). [문서: `project_stack_limit.md`]

```zig
// src/thread.zig:1412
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

- 기본 상한은 16 Mi 슬롯 = 128 MiB(`default_stack_limit`, `src/thread.zig:390`)이고, 호스트는
  `cl_vm_set_stack_limit`(`src/lib.zig:507`)로 바꾼다. 상한 검사는 `growStackAuto` 한 곳에 있다. 그 성장 경로는 cold로
  표시되어 핫 루프에는 `CHK_STK`의 비교 하나만 남는다.
- `CHK_STK`에서 멈추면 callee 프레임에는 아직 debug sym이 있는 명령이 없다(`chk_stk`는 optional debug sym). 그래서
  `stack_panic`(`src/thread.zig:1446`)은 pc · fp를 호출 지점으로 옮긴 뒤 unwind한다. 트레이스 맨 위가 재귀 호출 줄인
  이유다(실험 E5).
- 수백만 프레임의 트레이스는 양 끝에 compact frame을 `trace_edge_frames`(20)개씩만 남기고, 가운데를
  `... N frames omitted ...` 한 줄로 줄인다(`allocStackTraceCapped`, `src/debug.zig:717`). 실험 E5에서는 양 끝이 40줄씩
  찍힌다. 인라인된 재귀 한 단계 때문에 compact frame 하나가 두 줄(인라인 지점 + 호출자)이 되기 때문이다.

스택이 이동할 때 포인터 보정은 `growStackPrecise`(`src/thread.zig:1499`)가 한다. 제자리 `resize`가 실패하면 새 블록으로
복사하고, 프레임을 거슬러 올라가며 포인터를 고친다. 각 프레임의 호출 지점 pc로 `ptr_table`에서 포인터 레이아웃(`PtrSlot`
비트집합)을 찾고(`get_ptr_layout`, `src/thread.zig:285`), `patch_frame_ptrs`(`src/thread.zig:165`)로 옛 범위의 주소를 새
범위로 옮긴다.

레이아웃을 만드는 쪽은 0.5.12에 바뀌었다. 0.5.10까지는 트리 IR을 걷는 `bc_gen.zig`가 그때 열려 있는 지역 변수로
만들었다. 지금은 MIR 코드 생성기의 `setSiteLayout`(`src/mir_bc.zig:2291`)이 "이 지점에서 저장소가 살아 있을 수 있는 지역
변수"(may-live 집합)와 인자로 만든다. 만든 레이아웃은 `push_site_ptr_layout`(`src/bc_emit.zig:1399`)이 `ptr_table`에
적는다.

0.4.2 이후 0.5.10까지 이 보정의 결함이 다섯 번 드러났고, 0.5.12 ~ 0.5.13에 넷이 더 드러났다. 그 넷 가운데 N-77은
`ptr_table`의 결함이 아니다. VM 루프와 프레임 걷기가 옛 스택을 쥐고 있던 경우다. [문서: `project_stack_ptr_patch.md`,
`docs/releases/0.4.13.md` · `0.5.12.md` · `0.5.13.md`]

| 발견 | 결함 | 수정 |
|---|---|---|
| F-10 | 걷기 루프가 main(`.init`) 프레임에서 패치 없이 끝났고, `call_ptr` · `call_union` · `call_trait` 지점은 레이아웃을 남기지 않았다 | 2026-11-08 `c94f1569` |
| F-156 | wasm32: 8바이트 칸에 4바이트 포인터 둘이 들어가는데 위 절반을 놓치고, 아래 절반 보정이 칸 전체를 덮었다 | 0.4.13, `PtrSlot.ptr_hi` |
| F-157 | choice의 앞 case가 첫 payload 칸을 표시하면 뒤 case의 벡터는 첫 원소만 보정 | 0.4.13 |
| F-158 | 취소된 fiber의 cancel pad가 부른 `@deinit`이 스택을 옮기면 아래 프레임의 borrow가 옛 스택을 가리킴(pad 시작 pc가 `ptr_table`에 없었음) | 0.4.13, `gen_cancel_pads`가 pad 시작에 레이아웃 기록 |
| F-159 | wasm32: 칸의 두 절반이 서로 다른 case에서 포인터일 때 조건을 칸 단위로 합침 | 0.4.13, `PtrSlot.split` |
| N-86 | 스택 값을 빌린 trait 객체(`var s &Dyn[Shape] = &sq`)의 수신자 포인터가 레이아웃에 없었다 | 0.5.12. 시험 `functions/trait_borrow_stack_grow.cy` [회귀 시험 확인] |
| N-89 | `cunion` case에 담은 스택 주소. 태그가 없어 어느 case인지 모른다 | 0.5.12. union의 모든 case가 포인터를 담을 수 있는 칸을 보고, 값이 옮겨진 범위 안일 때만 고친다. 시험 `types/cunion_stack_grow.cy` [회귀 시험 확인] |
| N-95 | `[..N]&T`(부분 벡터)의 원소 주소 | 0.5.12. 시험 `types/partial_vector_stack_grow.cy` [회귀 시험 확인] |
| N-77 | C 콜백(C가 부른 몸체 있는 `#[extern]` 함수) 안에서 스택이 옮겨지면 VM 루프의 `stack`, 결과를 쓰는 C 연결 코드, 프레임 사슬 걷기가 옛 스택을 읽었다('write after free' · 'incorrect alignment' · segfault) | 0.5.13 `391697a3`. `CALL_HOST`가 `stack`을 다시 계산하고 걷기가 호스트 프레임을 지난다. [실행] `docs/study/repro/n77_extern_callback_stack_grow.cy`: 0.5.13은 `101` · `100001`, 0.5.10은 'integer overflow'로 abort(134) |

"회귀 시험 확인"은 그 시험이 `adade453`의 `src/behavior_test.zig`에 등록돼 있고 behavior 시험 전체가 통과함을 뜻한다(네
shard 합 1739/1739).

fiber 스택이 들어오면서 보정 대상도 늘었다. 멈춘 fiber는 자기를 시작한 스택의 borrow를 담고 있을 수 있다(`scope` 블록).
그래서 그 스택이 옮겨지면 멈춘 모든 fiber의 프레임도 걷는다(`patchFiberPtrs`, `src/thread.zig:1475`).

이 구조의 근본 약점은 "포인터가 어디 있는지를 런타임이 모른다"는 2.1절의 대가 그대로다. Go는 같은 문제를 GC용 stack
map으로 함께 풀기 때문에 GC 테스트가 이 부분도 지켜 준다. Cyber의 `ptr_table`은 스택 이동 한 곳에서만
쓰인다(`get_ptr_layout`의 호출처는 `growStackPrecise`와 `patchFiberPtrs`). 이동이 제자리 확장으로 끝나면 결함이
드러나지도 않는다.

0.5.10 판은 "C 콜백으로 VM에 다시 들어간 뒤의 이동"을 열린 위험으로 적었다. 이것은 그대로 결함이었고(위 표의 N-77)
0.5.13에 닫혔다. 대가도 문서화됐다. 스택이 옮겨지므로 C가 콜백을 가로질러 VM 지역 변수의 포인터를 쥐고 있으면 해제된
메모리를 가리킨다(`docs/releases/0.5.13.md`).

[실행] 실험 E8은 함수 포인터 호출(`call_ptr`) 아래 20만 단계 재귀로 스택을 옮긴다. 그 뒤 main의 `&x`와 인자로 넘긴
`&x`가 모두 맞는 값을 읽는다.

#### 예제로 보기: 스택이 정말 옮겨졌는지

실험 E8은 보정된 값이 맞다는 것만 보인다. 여기서는 지역 변수의 주소를 정수로 적어 두고 이동 자체를 관찰한다.

```cy
-- x05_move.cy
fn depth(n int) -> int:
    if n == 0:
        return 0
    return depth(n - 1) + 1

x := 42
p := &x
before := as[r64] *x
print(depth(10))
print(as[r64] *x == before)
print(depth(100000))
print(as[r64] *x == before)
p.* += 1
print(x)
```

```
10
true
100000
false
43
exit=0
```

- `before`는 `r64`라서 보정되지 않는다. 포인터 레이아웃은 타입이 스택 포인터를 담을 수 있는 슬롯만 표시한다. 그래서 옛
  주소가 그대로 남고, 새로 얻은 `*x`와 비교해 이동을 알 수 있다. 같은 프레임의 `p`(`&int`)는 보정되므로 `p.* += 1`이 새
  자리의 `x`를 `43`으로 만든다.
- `depth(10)`은 첫 511슬롯 안에서 끝나 주소가 같다. `depth(100000)`은 약 40만 슬롯이 필요하고, 511에서 1.5배씩이면
  17번째 성장에서 502,848슬롯이 된다. 그 가운데 제자리 `resize`가 한 번이라도 실패하면 주소가 바뀐다. 제자리 확장의
  성패는 할당자에 달렸으므로 `false`는 보장된 값이 아니라 이 플랫폼의 관찰이다.
- 이 예제가 raw pointer의 위험도 보여 준다. `*x`를 정수나 `Ptr[int]`로 적어 두었다가 깊은 호출 뒤에 쓰면 해제된 스택을
  가리킨다. 보정은 `&T`에 대한 약속이다. C는 스택을 옮기지 않아 이 문제가 없다. Go에는 `uintptr`로 바꾼 주소가 추적되지
  않는 같은 제약이 있다.

#### 예제로 보기: 재귀 한 단계의 스택 비용

상한을 바꿔 가며, 끝까지 도는 최대 깊이를 이분 탐색으로 찾는 C 호스트다. 0.5.13 소스로 만든 Linux x86_64 `libcyber.a`에
`zig cc -O1 -Isrc/include x05_host_stack.c libcyber.a`로 링크했다. 이 절 뒤의 호스트 예제도 같다. 시스템 gcc로 링크하면
Zig의 compiler-rt에 든 `__zig_probe_stack`이 없어 실패한다.

```c
// x05_host_stack.c
#include <stdio.h>
#include "cyber.h"

static int max_depth(CLVM* vm) {
    int lo = 0, hi = 1 << 22;
    char src[256];
    while (hi - lo > 1) {
        int mid = lo + (hi - lo) / 2;
        snprintf(src, sizeof src,
            "fn down(n int) -> int:\n    if n == 0:\n        return 0\n"
            "    return down(n - 1) + 1\n_ = down(%d)\n", mid);
        CLEvalResult res;
        if (cl_vm_eval(vm, CL_BYTES(src), &res) == CL_SUCCESS) lo = mid; else hi = mid;
    }
    return lo;
}

int main(void) {
    CLVM* vm = cl_vm_init();
    for (int kib = 64; kib <= 1024; kib *= 4) {
        cl_vm_set_stack_limit(vm, kib * 1024);
        int depth = max_depth(vm);
        printf("%4d KiB = %6d slots: depth %5d, %.2f slots per level\n",
            kib, kib * 128, depth, kib * 128.0 / depth);
    }
    cl_vm_deinit(vm);
    return 0;
}
```

```
  64 KiB =   8192 slots: depth  2044, 4.01 slots per level
 256 KiB =  32768 slots: depth  8188, 4.00 slots per level
1024 KiB = 131072 slots: depth 32764, 4.00 slots per level
exit=0
```

한 단계에 4슬롯(32바이트)이라는 값은 덤프에서 그대로 나온다.

```
--0 `fn down`
0:138 .chk_stk: ret=1, frame=15
...
0:181 .sub_ovf: %13 = %7 - %14 i64
0:186 .call: %8 = d.down(%13..%14) 0
```

- callee의 fp는 호출자의 `%8`이다. `frame=15`이지만 다음 프레임은 8슬롯 뒤에서 시작한다. 그리고 인라이너가 재귀를 한
  단계 펼쳐 `call` 하나가 두 단계를 내려간다. 그래서 한 단계는 8 / 2 = 4슬롯이다.
- 상한은 정확하다. 깊이 32764에서 쓴 131,056슬롯에 맨 위 프레임의 여유(`CHK_STK`는 `stack + frame_size`를 본다)를 더하면
  상한 131,072에 닿는다. 기본 상한 128 MiB(16 Mi 슬롯)라면 이 함수는 약 419만 단계까지 간다. E5에서 생략된 프레임이
  2,097,111개인 것도 `call` 하나에 8슬롯이라는 같은 계산이다.
- 이분 탐색의 절반은 'Stack overflow.' panic으로 끝난 eval이다. 같은 VM이 그 뒤에도 계속 돌고 결과가 어긋나지 않는 것은
  `failExec`가 스택을 511슬롯으로 되돌리기 때문이다(4.1절).

### 4.8 panic, unwind, sweep

panic은 두 곳에서 시작한다. VM 명령은 `panicStaticMsg`(`src/vm.c:314`)로 메시지 포인터와 길이를 `panic_payload` 한
칸(하위 48비트 포인터, 상위 16비트 길이)에 싣고 `RETURN(RES_PANIC)`으로 루프를 떠난다. 호스트 함수는
`t.ret_panic(msg)`(`src/thread.zig:1350`)로 메시지를 복사하고 0이 아닌 값을 돌려준다. 그 뒤는 같다.

```
exec_auto → handleExecResult (src/thread.zig:903) → handleInterrupt (:914)
  ├ main thread면 VM.stopSpawnedThreads()      플래그 2를 세우고 worker 풀이 빌 때까지 대기 (src/vm.zig:611)
  ├ unwinding이면 std.debug.panic("Panic during unwinding. TODO: Abort.")
  └ thread.panic (src/thread.zig:45)
       ├ recordPanicTrace → allocContextTrace   unwindStack + allocStackTraceCapped. fiber면 resume 지점으로 이어 걷는다
       ├ exitFibers                               root 스택으로 돌아간다
       ├ freeHeapPages (src/thread.zig:312)        힙의 모든 살아 있는 객체를 destroyObject(obj, fatal=true)
       ├ main이면 dropUnclaimedResults · runThreadCleanups(main)      cl_vm_add_cleanup으로 등록한 호스트 정리
       │  spawn 스레드면 VM.runThreadCleanups(t) (:580)    그 스레드가 등록한 것만(0.5.13, N-59)
       └ heap.releaseFreePages()                   한도까지 자란 힙을 돌려준다
```

`thread.panic`의 첫 주석은 0.4.2와 같이 "TODO: Run stack error destructors."다(`src/thread.zig:50`). 정확한 규칙은
이렇다. [판독]

1. 스택 프레임의 지역 변수에 대해서는 아무것도 돌지 않는다. `unwindStack`(`src/thread.zig:1633`)은 트레이스용
   `(pc, fp)`만 모은다.
2. `freeHeapPages`는 힙 페이지를 순서대로 훑으며 `destroyObject(obj, true)`를 부른다. `fatal = true`이면
   `destroyObject`(`src/heap_value.zig:669`)는 자식 값의 소멸(`destructValueAt`)을 건너뛰고 메모리만 돌려준다. 객체
   사이의 의존을 무시하고 한 번씩 해제하므로 이중 해제가 없다. 사용자 정의 `@deinit`은 바이트코드라 이 경로에서 돌지
   않는다. 주석이 이 설계를 요약한다: "Sweep frees each heap object disregarding any dependencies. Triggered from fatal
   error."(`src/thread.zig:310`)
3. 그래서 파일 디스크립터, 띄운 프로세스 같은 호스트 자원은 panic 뒤 새어 나간다. 0.4.21의
   `cl_vm_add_cleanup`(`src/lib.zig:105`)은 "panic · 중단으로 쓸려 나간 값의 호스트 자원"을 정리하는 콜백을 VM에 걸게
   한다. `thread.panic`이 sweep 뒤 `runCleanups`(`src/vm.zig:567`)로 그 콜백을 부른다.

   0.5.13은 정리를 등록한 스레드를 기록해(`cl_thread_add_cleanup`), spawn 스레드의 panic이 제 것만 부르게 했다. 그
   전에는 spawn 스레드가 panic하면 정리가 돌지 않아 그 스레드가 건 `os.trap`이 프로그램 끝까지 남았다(N-59, 시험
   `concurrency/spawn_panic_cleanup.cy`. 회귀 시험 확인).

   즉 Cyber의 panic은 Rust의 unwind(소멸자 실행)와 abort 사이의 중간 지점에 있다. 스크립트 소멸자는 돌리지 않되 호스트가
   명시적으로 등록한 정리만 돌린다.
4. 반대로 fiber 취소는 cancel pad를 거쳐 각 프레임의 소멸자를 돌린다(07장). 정상 경로의 정리와 panic 경로의 정리는
   규칙이 다르다. 그래서 소멸자의 부수 효과(로그, 원격 해제)에 기대는 코드는 panic 때 그 효과를 잃는다.

trace는 compact frame(`pc`, `fpOffset`)을 모았다가 `compactToStackFrame`(`src/debug.zig:617`)이 소스 위치로 바꾼다. pc →
debug sym 조회는 여전히 선형 탐색이다("TODO: Binary search.", `src/debug.zig:97`). 비용은 panic 경로에만 들고, 0.4.4의
trace 상한(40)으로 출력 길이도 묶였다. 인라인된 callee의 pc에는 `getInlineSite`(`src/debug.zig:780`)로 찾은 호출자 줄이
덧붙는다(실험 E6).

0.4.2 장의 두 결함은 고쳐졌다. 하나는 generator 안의 panic이 unwind를 죽이던 F-03(2026-11-04 `c8d85d6f`, 실험 E9)이다.
다른 하나는 `meta.stack_trace()`가 바깥 프레임 둘을 지우던 F-31(`0ea223d9`, 실험 E10)이다.

panic이 아닌데 같은 sweep으로 끝나는 길이 하나 더 있다. 프로그램이 끝까지 돈 뒤 `finishExec`가 부르는
`checkCycles`(`src/vm.zig:709`, 0.5.9)다. main 블록이 지역 변수와 전역 변수를 놓은 뒤에도 힙 객체가 남아 있으면, 이
함수는 'Reference cycle: ...' panic을 만들고 힙을 sweep한다(06장). 0.5.13에서 이 길에 결함 둘이 열려 있고, 둘 다 릴리스
뒤에 고쳐졌다.

- N-124(0.5.13에서 열림, 0.5.13 뒤 `f3dd45bc`에서 고침). `handleInterrupt`는 힙을 sweep하기 전에 `stopSpawnedThreads`를
  부르지만 0.5.13의 `checkCycles`는 부르지 않는다. 그래서 버려진 future의 spawn 스레드가 아직 도는 동안 힙을 sweep하고,
  `runCleanups`가 그 스레드가 쓰는 `Process`를 해제한다. [실행] 저장소의 회귀
  시험(`src/test/concurrency/ref_cycle_live_thread.cy`, `f3dd45bc`에 추가)의 본문을 0.5.13으로 돌리면 두 번 모두
  'reached unreachable code' 뒤 'integer does not fit in destination type'으로 abort(134)한다. `f3dd45bc` 빌드에서는
  'Reference cycle: 2 heap objects are still alive ...' panic(종료 1)이다.
- N-134(0.5.13에서 열림, 0.5.13 뒤 `79662d1f`에서 고침). 0.5.13은 프로그램 끝에서 전역 변수를 선언 순서로 소멸한다. 뒤
  전역 변수의 `@deinit`이 앞 전역 변수를 쓰면 이미 소멸한 값에 닿는다.

  [실행] `n134_global_order.cy`는 `global DONE []int = {}` 뒤에 `global G D = D{id: 1}`을 두고, `D.@deinit`이
  `DONE << self.id`를 하는 프로그램이다. 0.5.13에서는 `end`를 찍은 뒤 틀린 진단 'Reference cycle: 1 heap object is still
  alive after the program ended: `RawBuffer` x1. ...'로 끝난다(종료 1, Linux musl도 같음). `f3dd45bc` 빌드는 선언
  역순으로 소멸해 `end`만 찍고 종료 0이다. 순서가 반대라서 소멸한 전역 변수를 쓰게 되는 프로그램은 그 빌드가 'Cannot use
  the global `done`, which is already deinitialized. ...' panic으로 막는다(`vm.zCheckGlobal`, 0.5.13에는 없는 검사).

#### 예제로 보기: 소멸자가 도는 끝과 돌지 않는 끝

오류 반환, fiber 취소, panic이 같은 `@deinit`을 어떻게 다루는지 한 프로그램에서 본다.

```cy
-- x05_panic_drop.cy
type Res:
    name str

fn (&Res) @deinit():
    print('drop %{self.name}')

fn may_fail(ok bool) -> !int:
    r := Res{name: 'in error path'}
    if !ok:
        return error.Refused
    return 1

fn work():
    r := Res{name: 'in cancelled fiber'}
    suspend
    print('unreachable')

print(may_fail(false) !else -1)

f := fiber work()
_ = f.resume()
_ = f.cancel()

boxed := ^Res{name: 'boxed'}
plain := Res{name: 'plain'}
print('before panic')
panic('stop')
```

```
drop in error path
-1
drop in cancelled fiber
before panic
panic: stop

x05_panic_drop.cy:28:1 main:
panic('stop')
^
exit=1
```

| 끝나는 길 | 정리하는 쪽 | `@deinit` |
|---|---|---|
| `return error.Refused` | 컴파일러가 `return` 앞에 넣은 소멸 호출 | 돈다 |
| `f.cancel()` | cancel pad(04장 4.9절) | 돈다 |
| `panic('stop')` | `freeHeapPages`의 sweep | 돌지 않는다. `boxed`의 메모리는 해제되고 `plain`은 스택과 함께 버려진다 |

`drop boxed`도 `drop plain`도 없다. 힙에 있는 `boxed`조차 `destroyObject(obj, fatal=true)`가 사용자 소멸자를 부르지
않는다. `@deinit`은 바이트코드라 부르려면 VM을 다시 돌려야 한다. 또 sweep은 객체 사이의 의존을 무시하고 페이지 순서로
해제하므로, 그 소멸자가 읽을 필드가 이미 없어졌을 수 있다.

같은 모양(박스 하나, 지역 변수 하나, panic)을 다른 언어로 돌리면 이렇다.

| 프로그램 | panic 뒤에 찍힌 것 | 종료 코드 |
|---|---|---|
| Rust, 기본(`panic=unwind`) | `drop plain`, `drop boxed` | 101 |
| Rust, `-C panic=abort` | 없음 | 134(SIGABRT) |
| Go, `defer fmt.Println("deferred")` | `deferred` | 2 |
| Cyber | 없음 | 1 |

출력만 보면 Cyber는 `panic=abort`와 같다. 다른 점은 프로세스가 아니라 eval이 끝난다는 것이고, 그래서 메모리는 sweep이,
호스트 자원은 `cl_vm_add_cleanup`이 맡는다. 반드시 실행돼야 하는 정리(잠금 파일 지우기, 원격 해제)를 `@deinit`에만 두면
panic 때 빠진다. 실패가 예상되는 자리는 `!T`로 돌려주게 고친다. `may_fail`이 그 예다.

#### 예제로 보기: 스택 둘에 걸친 trace

fiber에는 자기 스택이 있으므로 fiber 안의 panic은 프레임 사슬이 스택 경계에서 끊긴다. `allocContextTrace`가 그 경계를
어떻게 잇는지 본다.

```cy
-- x05_fiber_panic.cy
fn check(n int):
    if n > 1:
        panic('bad value %{n}')

fn work():
    for 0..5 |i|:
        check(i)
        suspend

fn drive():
    f := fiber work()
    while f.resume() == .suspended:
        print('suspended')

drive()
```

```
suspended
suspended
panic: bad value 2

x05_fiber_panic.cy:4:9 check:
        panic('bad value %{n}')
        ^
x05_fiber_panic.cy:8:9 work:
        check(i)
        ^
core:6952:5 @fiber_entry[<FuncSig>]:
    @call(func, &args)
    ^
core:6892:34 Fiber.resume:
    return @bitCast(FiberStatus, @fiber_resume(self.state))
                                 ^
x05_fiber_panic.cy:13:11 drive:
    while f.resume() == .suspended:
          ^
x05_fiber_panic.cy:16:1 main:
drive()
^
exit=1
```

```
fiber 스택            check → work → @fiber_entry            unwindStack 한 번. 여기서 사슬이 끝난다
                                          │ fiber.prev_stack_ptr · prev_fp · prev_pc
main 스택             Fiber.resume → drive → main            FIBER_RESUME 명령의 pc(prev_pc - 3)에서 다시 unwindStack
```

- `@fiber_entry`는 fiber 스택의 바닥(offset 0) 프레임이다. 호출자가 없으므로 `Fiber` 객체에 적어 둔 재개한 쪽의 문맥으로
  건너간다. 재개가 겹쳐 있으면(`prev_fiber`) 이 걸음을 반복한다.
- 읽는 사람에게 필요한 답은 둘이다. 하나는 어디서 났는가(`check` · `work`)이고, 다른 하나는 누가 그때
  재개했는가(`drive`의 13행)다. 만든 자리(12행의 `fiber work()`)는 trace에 없다. 비동기 런타임들이 겪는 "만든 곳과 돌린
  곳이 다르다"는 문제이고, Cyber는 돌린 곳만 기록한다.
- fiber의 panic은 `resume()`의 결과로 돌아오지 않고 스레드 전체를 끝낸다. `'suspended'`가 두 번 찍힌 뒤 `drive`의 루프로
  돌아오지 않은 것이 그 때문이다. 0.5.14에서는 `core`의 두 줄 번호만 다르다(6976, 6916).

### 4.9 interrupt와 fuel

```c
// src/vm.c:395
#define CHECKPOINT() \
    do { \
        if (UNLIKELY(*(volatile u8*)t->c.interrupt || --t->c.fuel < 0)) { \
            RETURN(RES_INTERRUPT); \
        } \
    } while (false)
```

검사점은 여섯 곳에 있다. 역방향 `JUMP`(오프셋 <= 0, `src/vm.c:924`), `CALL`(`:986`) · `CALL_TRAIT`(`:1053`) ·
`CALL_PTR`(`:1085`) · `CALL_UNION`(`:1098`), `FIBER_RESUME`(`src/vm.c:1568`)이다. `vm.c` 안의 `CHECKPOINT()` 사용처는 이
여섯이 전부다. MIR 코드 생성기는 뒤로 뛰는 `goto`를 `Chunk.pushJumpBackTo`로 낸다(`src/mir_bc.zig:2350`). 그래서 모든
루프가 역방향 `jump`를 지난다는 전제는 0.5.12 뒤에도 같다.

`CALL` 안에서는 `stack += base` 이전에 검사하므로 `RETURN`이 저장하는 `(pc, fp)`가 호출자 프레임의 일관된 상태다.
`CHK_STK`에 검사점을 두지 않은 이유는 그때가 프레임 전환 도중(`stack -= ret_size`)이기
때문이다(`project_vm_interrupt.md` "구현 메모"). [판독]

- `t->c.interrupt`는 `u8*`이고 모든 스레드가 main 스레드의 `interrupt_flag`를 가리킨다. 스레드를 초기화할 때는 자기 것을
  가리키고(`src/thread.zig:537`), spawn 스레드는 이어서 main의 포인터를 받는다(`src/builtins/core.zig:2177`).

  예외는 끝난 spawn 스레드의 결과를 drop하는 동안이다. 그 drop은 멈추면 결과가 새므로, 지역 변수 `no_interrupt`를
  가리키게 바꾸고 fuel도 채운다(`src/worker.zig:361`).

  `cl_vm_interrupt`(`src/lib.zig:465`)는 `@atomicStore(..., 1, .release)`를 한 번 하고 `notifyProgressFromSignal()`로
  잠든 대기자를 깨운다. 값 2는 "main 스레드가 멈추는 중(panic, fuel 소진)이고 spawn 스레드가 끝나기를 기다린다"는
  뜻이고(`src/vm.h:827`), spawn 스레드를 세우는 데 쓴다.
- `fuel`은 스레드별 `i64`이고 eval 시작마다 `fuel_limit > 0 ? fuel_limit : INT64_MAX`로 채운다(`resetFuel`,
  `src/thread.zig:954`). 무제한도 같은 감소 분기를 지나므로 분기 수가 늘지 않는다. `--fuel < 0`이므로 fuel N은 검사점
  N개를 통과시키고 N+1번째에서 멈춘다(F-42, 0.4.4에서 이 의미로 문서 확정).
- `handleStop`(`src/thread.zig:931`)은 플래그가 1이면 'Interrupted.', 아니면 'Out of fuel.'을 panic 메시지로 넣는다.
  그리고 panic과 같은 unwind를 한 뒤 `error.Interrupted`(`CL_ERROR_INTERRUPT`)를 돌려준다. 요청 플래그는 여기서
  지워진다(`:937`). 다만 0.5.13부터는 호스트 호출 안(`host_depth > 0`, C 콜백이 돌린 VM 함수)에서 멈춘 경우에 플래그를
  남겨 둔다. 바깥 VM이 `CALL_HOST` 뒤의 검사에서 같은 요청을 보고 멈춰야 하기 때문이다.

비용을 어셈블리로 보면(aarch64, `-O2 -DCGOTO=1`) `JUMP` 핸들러에 붙는 것은 이것뿐이다. [실행: 어셈블리 생성]

```
ldrsh  x8, [x21, #2]        ; offset = (int16_t)pc[1]
cmp    x8, #0
b.gt   LBB1_22              ; 앞으로 뛰면 검사점을 건너뜀
ldr    x9, [x19, #144]      ; t->c.interrupt (포인터)
ldrb   w9, [x9]             ; *interrupt (volatile)
cbnz   w9, LBB1_174         ; RES_INTERRUPT 경로
ldr    x9, [x19, #128]      ; t->c.fuel
subs   x9, x9, #1
str    x9, [x19, #128]
b.lt   LBB1_174
LBB1_22: add x25, x21, x8, lsl #1 ...   ; pc += offset, 다음 dispatch
```

뒤로 뛸 때만 로드 셋 · 저장 하나 · 분기 둘이 붙는다. 이 어셈블리는 0.5.13의 `vm.c`에서 다시 뽑은 것이고, 0.5.10 판과
레이블 번호만 다르다(오프셋 128 · 144도 같다). 결정 문서의 측정은 fib +0.9%, for +2.1%(ReleaseFast, hyperfine 15회)다.
[문서]

HotSpot의 polling page 방식은 명령이 더 적다. 평소에는 결과를 버리는 로드 하나만 하고, JEP 312 이후에는 스레드 구조체
로드가 하나 더 있다. 분기는 없고 멈출 때만 페이지 보호로 trap한다. 그러나 그 방식은 JIT가 낸 네이티브 코드와 신호
처리기를 전제하므로 이식 가능한 C 인터프리터의 선택지가 아니고, fuel처럼 세는 일은 할 수 없다. Cyber는 그 대신 플래그
읽기와 fuel 감소를 한 조건식으로 묶어 검사점 하나가 두 한도를 함께 본다.

검사점 배치의 구멍과 그것을 메운 방법은 이렇다.

1. F-208(0.4.21): 조건 없는 `while:`에 본문이 `pass`뿐이면 반복이 자기 자신으로 뛰는 `jmp`(오프셋 0)가 된다. 검사가
   `offset < 0`에만 있어 이 루프에는 interrupt도 fuel도 듣지 않았다. `offset <= 0`으로 고쳤다. 앞으로 뛰는 점프의
   오프셋은 0이 될 수 없어 다른 점프의 비용은 그대로다.

   이 결함은 교훈적이다. "모든 루프는 역방향 점프를 지난다"는 불변식이 "역방향"의 정의(음수인가, 0 이하인가)에서 새었다.
   검사점을 back-edge 명령의 의미 안에 넣는 대신 오프셋의 부호로 추론했기 때문이다(8절).
2. 호스트 함수 안: `CALL_HOST`에는 검사점이 없다. 0.4.21이 `cl_thread_interrupted(t)`(`src/lib.zig:101`)를 공개해 오래
   막히는 호스트 함수가 스스로 플래그를 보게 했다. `os.cmd`가 그것으로 실행 중인 프로그램을 끝내고
   멈춘다(`project_os_cmd.md`). 호스트가 이것을 보지 않으면 여전히 끊을 수 없다. 0.5.11은 `net`의 소켓을 모두
   non-blocking으로 바꾸고 대기를 100 ms씩 끊어 이 플래그를 보게 했다(`docs/releases/0.5.11.md`). 0.5.13의 `CALL_HOST`
   뒤 검사(4.5절)는 호스트 함수가 돌아온 뒤의 일이라, 막힌 호출 자체를 끊지는 못한다.
3. 대기: `zAwait`(`src/vm.zig:1356`)는 0.4.2처럼 spin하지 않고 worker 풀의 progress epoch에 잠들며, 깨어날 때마다
   플래그를 본다. `time.sleep`과 timer 대기는 100 ms 단위로 잠들며 interrupt를 본다(`max_timer_sleep_ns`,
   `src/fiber_wait.zig:80`, 0.5.10 릴리스 노트). 즉 이 경로의 interrupt 지연 상한은 100 ms다.
4. fuel은 스레드마다 따로 센다. 스크립트가 스레드를 많이 만들면 총량이 늘어난다(`spawn` 자체가 호출이라 상한은 있다).

fuel은 시간이 아니라 검사점 수라서 같은 바이트코드면 같은 지점에서 멈춘다. 그러나 "같은 소스면 같은 바이트코드"는
성립하지 않는다. 실험 E11에서는 같은 소스 줄 `print(n)`이 자리에 따라 다르게 내려갔다. `f` 본문의 원래 자리에서는
`call_host int_fmt`(검사점 없음)였고, `f(n + 1)`이 호출자(main과 `f` 자신)에 한 단계 인라인된 자리에서는
`call core.to_print_string`(검사점 하나)이었다. 재귀 호출 `call f`도 인라인 때문에 두 단계에 한 번만 남는다.

인라이너의 결정, 0.5.10의 lazy function body(본문을 닿을 때만 컴파일), core의 구현 변경이 모두 fuel 소비를 바꾼다.
0.5.12의 MIR 전환은 코드 생성기를 통째로 바꿨는데도 E11의 두 스크립트는 0.5.10과 같은 줄 수를 찍었다. 인라인
정책(`src/inline_policy.zig`)과 검사점의 위치가 그대로 옮겨졌기 때문이지 보장된 성질은 아니다. 에이전트 재현성에 fuel을
쓰려면 "같은 Cyber 빌드 + 같은 소스"까지만 결정적이라고 봐야 한다. 이 성질은 `src/tools/check_deterministic.sh`가
지킨다(2026-12-24, `task verify`의 한 단계). 예제를 프로세스 둘로 컴파일해 명령 · 레지스터 · 함수 id · 함수의 순서가
같은지 견준다. 상수에 든 주소만 프로세스마다 달라서 비교에서 뺀다.

#### 예제로 보기: 검사점 수를 재는 호스트

fuel N이 검사점 N개를 통과시키므로, 끝까지 도는 가장 작은 fuel이 곧 프로그램이 지난 검사점의 수다. 이것을 이분 탐색으로
찾으면 fuel이 무엇을 세는지가 보인다.

```c
// x05_host_fuel.c
#include <stdio.h>
#include "cyber.h"

static CLResultCode eval_with(CLVM* vm, const char* src, int64_t fuel) {
    CLEvalResult res;
    cl_vm_set_fuel(vm, fuel);
    return cl_vm_eval(vm, CL_BYTES(src), &res);
}

// The smallest fuel that lets the script end: the number of checkpoints it passes.
static void count(CLVM* vm, const char* label, const char* src) {
    int64_t lo = 0, hi = 1 << 20;
    if (eval_with(vm, src, hi) != CL_SUCCESS) { printf("%-28s failed\n", label); return; }
    while (hi - lo > 1) {
        int64_t mid = (lo + hi) / 2;
        if (eval_with(vm, src, mid) == CL_SUCCESS) hi = mid; else lo = mid;
    }
    // Fuel 0 means no limit, so 0 and 1 checkpoints look the same.
    if (hi == 1) printf("%-28s 0 or 1\n", label);
    else printf("%-28s %lld\n", label, (long long)hi);
}

int main(void) {
    CLVM* vm = cl_vm_init();
    count(vm, "straight line", "a := 1\nb := a + 2\n_ = b\n");
    count(vm, "loop x100", "s := 0\nfor 0..100 |i|:\n    s += i\n");
    count(vm, "loop x100, long body",
        "s := 0\nfor 0..100 |i|:\n    s += i * i - i\n    s = s % 1000 + i * 3\n    s = s * 7 - i\n");
    count(vm, "loop x100, inlined call",
        "fn tiny(x int) -> int:\n    return x * 3 + 1\n"
        "s := 0\nfor 0..100 |i|:\n    s += tiny(i)\n");
    count(vm, "loop x100, call through ptr",
        "fn tiny(x int) -> int:\n    return x * 3 + 1\n"
        "type Fn1 = fn(int) -> int\nvar f Fn1 = tiny\n"
        "s := 0\nfor 0..100 |i|:\n    s += f(i)\n");
    count(vm, "recursion depth 100",
        "fn down(n int) -> int:\n    if n == 0:\n        return 0\n    return down(n - 1) + 1\n"
        "_ = down(100)\n");
    cl_vm_deinit(vm);
    return 0;
}
```

```
straight line                0 or 1
loop x100                    100
loop x100, long body         100
loop x100, inlined call      100
loop x100, call through ptr  200
recursion depth 100          50
exit=0
```

| 줄 | 검사점의 출처 |
|---|---|
| `loop x100` | back-edge `jump` 100 |
| `long body` | 같은 100. 본문이 몇 명령이든 세지 않는다 |
| `inlined call` | 같은 100. `tiny`가 펼쳐져 `call`이 없다 |
| `call through ptr` | `jump` 100 + `call_ptr` 100. 함수 값의 대상은 실행 때 정해지므로 인라인되지 않는다 |
| `recursion depth 100` | `call` 50. 재귀가 한 단계 펼쳐져 두 단계에 하나다 |

- 출력의 둘째 줄과 넷째 줄은 하는 일이 다른데 fuel이 같고, 넷째 줄과 다섯째 줄은 하는 일이 같은데 fuel이 두 배다. fuel은
  일의 양이 아니라 "돌아올 기회의 수"다. 끝없는 실행은 검사점을 끝없이 지나므로 무한 실행을 막는 데는 충분하다. 과금이나
  공정한 분배의 단위로는 맞지 않는다.
- 검사점 사이의 최대 거리는 함수 본문 크기로 묶이므로, 시간 상한이 필요하면 fuel에 `cl_vm_interrupt` 타이머를 함께 건다.
  둘은 같은 조건식에서 검사되어 추가 비용이 없다.
- 이 표의 수는 0.5.13의 인라인 정책에 묶인 값이다. 호스트가 특정 fuel 값에 맞춘 시험을 쓰면 컴파일러가 바뀔 때 깨진다.

#### 예제로 보기: 호스트 함수 안의 멈춤 요청

100 ms 뒤 다른 스레드가 `cl_vm_interrupt`를 부른다. 스크립트 루프, 요청을 보지 않는 호스트 함수, 요청을 10 ms마다 보는
호스트 함수가 각각 언제 멈추는지 비교한다. 시간은 구간으로만 찍는다.

```c
// x05_host_stop.c
#include <pthread.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>
#include "cyber.h"

static long now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

// Blocks for `ms` and never looks at the stop request.
static CLRet nap_deaf(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    int64_t ms = cl_thread_int(t);
    usleep(ms * 1000);
    *ret = ms;
    return CL_RET_OK;
}

// Waits in slices of 10 ms and returns early when the eval is asked to stop.
static CLRet nap_polite(CLThread* t) {
    int64_t* ret = cl_thread_ret(t, sizeof(int64_t));
    int64_t ms = cl_thread_int(t);
    int64_t done = 0;
    while (done < ms && !cl_thread_interrupted(t)) { usleep(10 * 1000); done += 10; }
    *ret = done;
    return CL_RET_OK;
}

static bool loader(CLVM* vm, CLSym* mod, CLBytes uri, CLLoaderResult* res) {
    if (uri.len == 4 && uri.ptr[0] == 'h' && uri.ptr[1] == 'o') {
        cl_mod_add_func(mod, CL_BYTES("deaf"), CL_BIND_FUNC(nap_deaf));
        cl_mod_add_func(mod, CL_BYTES("polite"), CL_BIND_FUNC(nap_polite));
        res->src = CL_BYTES("#[bind] fn deaf(ms int) -> int\n#[bind] fn polite(ms int) -> int\n");
        return true;
    }
    return cl_default_loader(vm, mod, uri, res);
}

static void print_out(CLThread* t, CLBytes s) { (void)t; printf("%.*s", (int)s.len, s.ptr); }

static void* stop_after_100ms(void* vm) {
    usleep(100 * 1000);
    cl_vm_interrupt(vm);
    return NULL;
}

static void run(CLVM* vm, const char* label, const char* src) {
    CLEvalResult res;
    pthread_t th;
    long start = now_ms();
    pthread_create(&th, NULL, stop_after_100ms, vm);
    CLResultCode code = cl_vm_eval(vm, CL_BYTES(src), &res);
    long took = now_ms() - start;
    pthread_join(th, NULL);
    printf("[%s] %s, stopped %s\n", label, code == CL_ERROR_INTERRUPT ? "CL_ERROR_INTERRUPT" : "other",
        took < 100 ? "early" : took < 250 ? "within 150 ms of the request" : "only when the call returned");
}

int main(void) {
    CLVM* vm = cl_vm_init();
    cl_vm_set_loader(vm, loader);
    cl_vm_set_printer(vm, print_out);
    run(vm, "loop", "while:\n    pass\n");
    run(vm, "deaf", "use host\nx := host.deaf(1000)\nprint('after the call')\n");
    run(vm, "polite", "use host\nx := host.polite(1000)\nprint('after the call')\n");
    cl_vm_deinit(vm);
    return 0;
}
```

```
[loop] CL_ERROR_INTERRUPT, stopped within 150 ms of the request
[deaf] CL_ERROR_INTERRUPT, stopped only when the call returned
[polite] CL_ERROR_INTERRUPT, stopped within 150 ms of the request
exit=0
```

- `deaf`는 요청이 100 ms에 왔는데도 1초를 다 잔다. VM은 C 프레임을 중간에 끊을 방법이 없다. `polite`는
  `cl_thread_interrupted`를 보고 스스로 돌아온다. 멈춤의 지연은 호스트 함수의 폴링 간격이 정한다.
- 두 경우 모두 `after the call`이 찍히지 않는다. `CALL_HOST`는 `CHECKPOINT()`가 없지만 호스트 함수가 돌아온 직후
  `*interrupt || fuel < 0`을 본다(`src/vm.c:1047`). 그래서 다음 명령이 돌기 전에 멈춘다. `polite`가 도중에 돌려준
  값(`done`)도 스크립트에는 보이지 않는다.
- 호스트 함수를 쓰는 쪽의 규칙은 하나다. 막힐 수 있는 호출은 짧게 나눠 기다리고 사이마다 `cl_thread_interrupted`를 본다.
  std의 `net`과 timer가 100 ms 단위로 하는 일이 이것이다.

### 4.10 메모리 한도

0.4.5(`b7fdf554`, F-41)부터 VM의 모든 할당은 계수 래퍼 `MemAccount`(`src/mem_account.zig`)를 지난다. 래퍼는 요청을
거부하지 않는다. 한도는 깨끗한 panic으로 끝낼 수 있는 성장 지점에서만 검사한다.

- 스레드 힙: `Heap.growHeapPages`(`src/heap.zig:505`), `allocBigObject`(`:1145`), `new_byte_buffer`(`:1410`)
- 스택: `growStackAuto`, `growStackPrecise`

성장이 한도에 걸리면 'OutOfMemory' panic이 난다. panic 뒤에는 `releaseFreePages`와 `resetStack`이 메모리를 돌려주므로
같은 한도로 다음 eval이 돈다. [문서: `project_memory_limit.md`]

설계 선택의 요점은 두 가지다.

1. "할당자가 거부하면 VM이 오류를 돌려준다"는 모델을 버렸다. N번째 할당만 실패시키는 퍼즈에서 컴파일러와 런타임의 할당
   지점 수백 곳이 실패를 삼키거나, 누수하거나, 프로세스를 죽였기 때문이다. 대신 한도를 "스크립트가 무언가를 키우는
   곳"에서만 본다.
2. 한도는 힙이 아니라 VM 전체의 바이트에 건다. 컴파일러와 로드한 모듈이 쓰는 약 2 MiB도 여기에 들어간다. 호스트가
   지키려는 것은 프로세스 메모리이기 때문이다.

대가도 있다. 컴파일 단계와 호스트 함수의 할당은 세기만 하고 막지 않는다. `fits`와 실제 할당이 원자적이지 않아, spawn
스레드 여럿이 동시에 자라면 한 번의 성장 크기만큼 한도를 넘을 수 있다. 스택은 복사하는 동안 옛 블록과 새 블록을 같이
쥐므로 여유의 약 40%까지만 자란다.

#### 예제로 보기: 한도는 성장 지점에서만 걸린다

이미 쓰고 있는 양보다 낮은 한도(1바이트)를 걸고 두 스크립트를 돌린 뒤, 한도를 올려 간다.

```c
// x05_host_memory.c
#include <stdio.h>
#include "cyber.h"

static void print_out(CLThread* t, CLBytes s) { (void)t; printf("%.*s", (int)s.len, s.ptr); }

static void run(CLVM* vm, const char* label, const char* src) {
    CLEvalResult res;
    if (cl_vm_eval(vm, CL_BYTES(src), &res) == CL_SUCCESS) { printf("[%s] ok\n", label); return; }
    CLBytes s = cl_vm_error_summary(vm);
    int n = 0;
    while (n < (int)s.len && s.ptr[n] != '\n') n++;
    printf("[%s] %.*s\n", label, n, s.ptr);
    cl_vm_freeb(vm, s);
}

int main(void) {
    const char* sum = "s := 0\nfor 0..1000 |i|:\n    s += i\nprint(s)\n";
    const char* grow = "xs := Array[int]{}\nwhile xs.len() < 1000000:\n    xs.append(1)\nprint(xs.len())\n";
    const int64_t mib = 1024 * 1024;
    CLVM* vm = cl_vm_init();
    cl_vm_set_printer(vm, print_out);
    cl_vm_set_memory_limit(vm, 1);
    run(vm, "limit 1 byte, sum", sum);
    run(vm, "limit 1 byte, append", grow);
    cl_vm_set_memory_limit(vm, cl_vm_memory_used(vm) + 4 * mib);
    run(vm, "+4 MiB, append", grow);
    cl_vm_set_memory_limit(vm, cl_vm_memory_used(vm) + 12 * mib);
    run(vm, "+12 MiB, append", grow);
    cl_vm_set_memory_limit(vm, cl_vm_memory_used(vm) + 64 * mib);
    run(vm, "+64 MiB, append", grow);
    cl_vm_deinit(vm);
    return 0;
}
```

```
499500
[limit 1 byte, sum] ok
[limit 1 byte, append] panic: OutOfMemory
[+4 MiB, append] panic: OutOfMemory
[+12 MiB, append] panic: OutOfMemory
1000000
[+64 MiB, append] ok
exit=0
```

- 1바이트 한도에서 `sum`이 끝까지 돈다. 컴파일러의 할당은 세기만 하고, 스크립트가 힙이나 스택을 키우지 않으면 한도를
  보는 코드에 닿지 않는다. 한도의 정의가 "넘으면 실패"가 아니라 "키우려 할 때 실패"라는 것이 여기서 드러난다.
- 백만 개의 `int`는 8 MB(7.6 MiB)인데 12 MiB로도 모자란다. `ensure_cap`이 새 버퍼를 잡고 복사한 뒤에 옛 버퍼를 놓으므로,
  둘이 함께 잡혀 있는 순간이 있기 때문이다. 1.5배 성장이면 옛 용량은 새 용량의 약 2/3이다. 그래서 마지막 성장에는 적어도
  8 MB의 5/3인 13.3 MB가 필요하고, 이것은 12 MiB(12.6 MB)를 넘는다. 4.10절이 스택에 대해 적은 "옛 블록과 새 블록을 같이
  쥔다"가 `Array`에도 그대로 있는 셈이다. 호스트가 한도를 정할 때는 데이터 크기가 아니라 이 순간 최대치를 기준으로
  잡아야 한다.
- 세 번 실패한 VM이 마지막 줄에서 백만 개를 채운다. panic마다 sweep과 `releaseFreePages`가 메모리를 돌려주었다는 뜻이다.
  그래도 `cl_vm_memory_used(vm) + N`은 매번 다시 재야 한다. 컴파일한 청크는 남으므로 바닥이 조금씩 오르기 때문이다.

### 4.11 `cl_vm_validate`는 세션을 리셋하지 않는다

0.4.4(`707b03e1`, F-05) 전에는 `cl_vm_validate`가 `VM.compile`을 거쳐 `resetVM()`을 불렀다. 그래서 REPL이나 에이전트
루프처럼 `persist_main`으로 상태를 잇는 세션에서는 검증만 해도 이월된 지역 변수와 선언이 사라졌다.

지금의 `VM.validate`(`src/vm.zig:432`)는 eval과 같은 `cont` 컴파일을 현재 세션 위에서 하고, 실행하지 않는다. 검증한
소스의 선언은 `main_discarded`로 다음 eval에 넘기지 않는다. 코드 생성은 건너뛰지 않는다. 검증 중 처음 로드된 모듈과
템플릿 인스턴스를 다음 eval이 그대로 부를 수 있어야 하기 때문이다. 그 모듈의 `@init`은 검증에서 돌지 않고, 다음에 실제로
도는 프로그램이 `rt_ready && !rt_inited` 조건으로 대신 돌린다. [문서: `project_vm_validate.md`]

VM 런타임의 관점에서 요점은 컴파일 결과(청크, 바이트코드)가 살아 있는 기간과 실행 상태(전역 변수 초기화)가 살아 있는
기간을 분리해야 했다는 것이다. 청크는 VM이 끝날 때까지 남는다(eval마다 약 9.6 KB, `project_memory_limit.md` "eval마다
남는 메모리").

### 4.12 SIMD 문자열 검색과 F-160

`str.index`는 `src/string.zig`의 `indexOf`(`:310`)로 간다. 여기서 첫 바이트와 마지막 바이트를 동시에 거르는 SIMD
strstr(0x80.pl 방식)이 돈다. 벡터 크기는 `std.simd.suggestVectorLength(u8)`가 정한다(NEON 16, AVX2 32, AVX-512 64).
0.4.2 이후에는 벡터 8개씩 `@reduce(.Min)`으로 축약하는 2단계 루프를 더했다. 그래서 첫 바이트가 드문 입력(`index_rare`)이
57 → 33 ms가 됐다(Apple Silicon, `project_string_index_simd.md`). [문서]

F-160(0.4.14, `4d47ac76`)은 이 장이 다루는 이식성 문제의 표본이다. 한 바이트를 찾는 `indexOfCharSimdFixed4`는 AVX2용
inline asm이었고, 결함이 둘 있었다.

- 128바이트 블록의 넷째 32바이트(96 ~ 127)에서 맞으면 셋째 벡터의 마스크(0)로 `@ctz`를 계산해 `블록 시작 + 128`을
  돌려줬다.
- 뒤의 asm 문이 앞 asm 문의 `ymm1` ~ `ymm3`을 선언 없이 읽었다.

배포된 Linux x64 바이너리에서는 `s.split('\n')`이 두 줄을 이어 붙이는 식으로 조용히 틀렸다. arm64와 AVX2 없는
x86_64에서는 맞았다. 이 결함은 CI의 문서 생성 단계가 `endswith` 하나를 빠뜨린 것에서 발견됐다.

수정은 asm을 Zig `@Vector` 코드로 바꾸는 것이었다. 주석은 LLVM이 같은 `vpcmpeqb` · `vpor` · `vpmovmskb`를 낸다고
적는다(`src/string.zig:137` ~ `140`). 테스트는 벡터 크기 16, 32, 64를 모두 돌려, 이 기계에 없는 x86 경로의 논리도
확인한다.

이 장에서 AVX2 경로는 실행하지 못했다. 6절의 기계는 aarch64이고, 4절의 예제를 돌린 0.5.13 배포 Linux x86_64 바이너리에는
`ymm` 레지스터를 쓰는 명령이 없다(`objdump -d`로 0건).

교훈은 "아키텍처별 손 최적화 경로는 그 아키텍처의 CI에서 같은 테스트가 돌 때만 안전하다"는 것이다. F-220(`IDIV`)과 같은
축의 결함이다.

### 4.13 성능: 시작 비용이 일급 지표다

0.4.3 → 0.5.9 사이에 본문 실행 시간은 그대로였는데 wall time은 모든 벤치에서 12 ~ 52% 늘었다. 늘어난 만큼은 거의 컴파일
시간이었다. core와 std가 커지는 만큼, 쓰지 않는 함수 본문의 sema와 코드 생성이 모든 프로그램의 시작 비용이 됐다.
`use os` + `print(1)`에서 컴파일하는 함수 696개 가운데 도달하는 것은 약 119개였다.

0.5.10은 core와 std의 본문을 IR이 처음 가리킬 때만 검사하고 생성하게 바꿨다. `call`, 함수 값, `release`, trait 구현
해석이 IR이 본문을 가리키는 경우다. 그 결과 `use os` + `print(1)`이 17.8 ms에서 9.8 ms가 됐다(M1 Max, ReleaseSafe,
hyperfine). 사용자 소스는 지금도 모두 검사한다. [문서: `project_startup_compile_cost.md`]

시작 비용은 그 뒤 두 번 더 움직였다. [문서: `docs/releases/0.5.11.md`, `0.5.12.md`]

- 0.5.11은 시작 비용을 줄였다. 표준 모듈의 extern 함수를 처음 부를 때 묶고, 흔한 서명은 실행 파일에 든
  트램펄린(`src/builtins/ffi_tramp.zig`)으로 부른다. 그래서 시작 때 TinyCC를 띄우지 않는다(`use os` + `print(1)` 9.6 →
  8.6 ms).
- 0.5.12의 MIR은 반대로 컴파일 시간을 늘렸다. 같은 프로그램은 약 +9%(0.8 ms), 큰 스크립트의 `cyber compile`은 +26 ~
  +37%다. 대신 레지스터를 지역 변수의 lifetime에 따라 배정하고 복사를 합쳐 핫 루프가 빨라졌다(벤치 for −9%, heap −10%,
  나머지 ±3%).

아래 표는 이 장에서 다시 잰 값이다(M1 Max, ReleaseSafe, macOS). [실행]

- 0.5.13(`adade453`)과 0.5.10(`c2e4dbd0`)을 같은 자리에서 번갈아 쟀다.
- wall time은 hyperfine `-N -w 3 -r 20`의 평균이고, 본문 시간은 스크립트가 찍는 `time:`의 15회 중앙값이다.
- 벤치 파일은 `src/test/bench/`의 것을 그대로 썼다. wall time용 `*_nt.cy`는 `os.now()` 줄만 뺀 것이다.
- 잴 때 기계에서 다른 작업이 함께 돌고 있었다. 그래서 wall time은 옛 판의 값(0.5.10 `print(1)` 7.3 ms, `string/index`
  75.1 ms)보다 크고 편차도 크다(`string/index`는 ±13 ~ 17 ms). 두 열의 차이가 편차보다 작은 행은 "같다"로만 읽어야 한다.

| 대상 | 0.5.13 wall | 0.5.10 wall | 0.5.13 본문 | 0.5.10 본문 |
|---|---|---|---|---|
| `print(1)` | 9.3 ms | 8.8 ms | | |
| `use os` + `print(1)` | 11.4 ms | 11.5 ms | | |
| fib(30) | 31.9 ms | 30.6 ms | 21.4 ms | 22.4 ms |
| for(100만 append + 합) | 37.9 ms | 39.0 ms | 26.3 ms | 29.8 ms |
| `string/index` | 94.1 ms | 94.9 ms | 64.5 ms | 58.8 ms |
| `string/index_rare` | 69.3 ms | 62.1 ms | 37.3 ms | 37.0 ms |

표에서 읽을 수 있는 것은 둘이다.

- 본문 시간에서 for가 약 12% 줄었다. 릴리스 노트의 −9%와 같은 방향이다.
- 시작 비용(`print(1)`, `use os`)은 0.5.11의 절약과 0.5.12의 증가가 상쇄되어 0.5.10과 구별되지 않는다.

`string/index`의 차이는 이 측정의 편차 안이다. 그 본문은 Zig의 SIMD 검색이 지배하고, 그 코드는 바뀌지 않았다.
Linux(musl) 바이너리의 시간은 이번에 다시 재지 않았다. 0.5.10 판의 기록은 `print(1)` 4.0 ms, `use os` + `print(1)` 5.6
ms, fib 26.7 ms였다.

비교를 위해 같은 기계에서 다른 구현의 fib(30) 본문 시간도 이번에 다시 쟀다(15회 중앙값). Lua 5.5.1은 48.5 ms, LuaJIT
인터프리터(`-joff`)는 35.4 ms, LuaJIT(JIT)는 5.8 ms, CPython 3.15.3은 74.1 ms다.

Cyber의 21.4 ms는 인터프리터들보다 빠르지만 공정한 비교는 아니다. Cyber의 인라이너는 재귀를 한 단계 펼쳐 실제 `call`
수를 절반 가까이로 줄인다(4.5절의 덤프). 또 정적 타입이라 덧셈 명령에 태그 검사가 없다. 동적 언어 VM과의 차이는 dispatch
구조보다 이 두 요인에서 온다고 보는 것이 맞다. 다만 분리해 재지는 않았다.

플랫폼에 따른 차이는 두 가지다.

1. 시작 시간. 0.5.10 판의 측정에서 Linux 바이너리의 시작이 3 ms 남짓 빨랐다. 정적 musl 빌드라 dyld가 없고, 시작 때
   TinyCC로 libc 접착 코드를 컴파일하는 `initBindLib`도 없었기 때문이다. `initBindLib`이 없는 것은 musl 타깃에서 FFI가
   기본으로 꺼지기 때문이다(`build.zig:420` `.ffi = !target.cpu.arch.isWasm() and !target.abi.isMusl()`). 정적 musl
   바이너리는 자기 자신을 dlopen하지 못한다고 주석이 그 이유를 적는다. 0.5.11이 macOS 쪽에서도 그 컴파일을 없앴으니 이
   차이는 줄었을 것이다(다시 재지 않음).
2. `os.now()`. 같은 이유로 Linux musl 바이너리에서는 `os.now()`가 'Calling an extern function requires FFI, which this
   build disables (-Dffi=false).' panic이다. `os.now`가 Linux에서 `lc.clock_gettime` extern을 부르기
   때문이다(`src/std/os.cy:1472` ~ `1481`). 0.5.13 musl 바이너리로 다시 돌려 같은 panic을 확인했다. trace는
   `os:1481:12 now:`이고 종료 코드는 1이다. macOS에서는 `true`가 나온다. 배포 Linux 바이너리는 `x86_64-linux-gnu`라
   해당하지 않는다. 그러나 musl이나 FFI 없는 임베딩에는 시간 측정 API가 없다는 뜻이다(발견 D-3, S-2. 열림).

### 4.14 `GLOBAL_ADDR`: 0.5.10 뒤에 더해진 유일한 명령

0.5.11(`544fcbab`, N-2 · O-1 · O-2)은 관리 타입 전역 변수의 주소를 얻는 명령을 `const_64`에서 새 opcode `GLOBAL_ADDR`로
바꿨다.

```c
// src/vm.c:2029
CASE(GLOBAL_ADDR): {
    // The address of a global that holds heap values. The global belongs to the main thread (id 0): a spawned
    // thread that used it would race the main thread's refcounts and could leave a value of its own heap in it.
    if (t->c.id != 0) {
        zPanicGlobalOffMain(t, READ_U48(6));
        RETURN(RES_PANIC);
    }
    stack[pc[1]] = READ_U64(2);
    pc += 9;
    NEXT();
}
```

전역 변수는 VM에 하나이고 힙은 스레드마다 따로다(07장). 이 구조에서 spawn 스레드가 힙 값을 든 전역 변수를 쓰면 다른
스레드의 참조 계수와 경쟁하거나 제 힙의 값을 전역 변수에 남긴다. 0.5.11은 정적 검사를 두는 대신 명령 하나에 스레드 번호
비교를 넣어 panic으로 막았다(`zPanicGlobalOffMain`, `src/vm.zig:1586`). main 스레드의 비용은 로드 하나와 분기 하나다.
값만 든 전역 변수(`int` 등)는 여전히 `const_64`다.

이 장의 주제로 보면, 2.1절의 대가("런타임이 슬롯의 의미를 모른다")를 컴파일러가 명령 선택으로 메운 또 하나의 예다. 어느
전역 변수가 힙 값을 드는지는 타입이 알고, VM은 그 결론을 opcode로만 받는다. 0.5.13 뒤(`79662d1f`)에는 소멸한 전역 변수의
사용을 막는 검사(`zCheckGlobal`)가 같은 자리에 더해졌다(4.8절의 N-134). [판독. 동작은 07장 · 10장 O-1 · O-2의 실행]

#### 예제로 보기: 스레드에서 닿는 전역의 경계

`int` 전역 변수와 `[]str` 전역 변수를 spawn 스레드에서 쓴다. 막힌 쪽은 고친 꼴을 함께 둔다.

```cy
-- x05_global_thread.cy
global COUNT int = 0
global NAMES []str = {}

fn bump() -> int:
    COUNT += 1
    return COUNT

fn add(s str) -> int:
    NAMES << s
    return NAMES.len()

fn added(names []str, s str) -> []str:
    var res []str = names
    res << s
    return res

print(add('main'))
print(spawn bump().await())
NAMES = spawn added(NAMES, 'worker').await()
print(NAMES)
print(spawn add('worker').await())
```

```
1
1
{'main', 'worker'}
panic: Spawned thread panicked: A spawned thread cannot use the global `NAMES`. A global that holds heap values belongs to the main thread. Pass the value as an argument of `spawn`, and send the result back through the future.

core:6476:5 Future.await:
    @await_(as[&FutureValue[T]] self.inner)
    ^
x05_global_thread.cy:22:7 main:
print(spawn add('worker').await())
      ^
exit=1
```

| 스레드의 함수 | 전역 변수의 타입 | 주소를 얻는 명령 | 결과 |
|---|---|---|---|
| `bump` | `int` | `const_64` | 통과. main과 같은 메모리를 잠금 없이 고친다 |
| `add` | `[]str` | `global_addr` | main에서는 통과, 스레드에서는 panic |
| `added` | 전역 변수를 쓰지 않음 | 없음 | 인자는 스레드 힙으로 복사되고, 결과는 `await`가 main 힙으로 복사한다 |

- 같은 `add`가 첫 줄에서는 `1`을 찍고 마지막 줄에서는 멈춘다. 검사가 함수의 타입이 아니라 실행하는 스레드의
  번호(`t->c.id`)를 보기 때문이다. Rust라면 `static mut`이나 `Sync` 경계로 컴파일 때 거절할 일이다. 대신 "이 함수는 어느
  스레드에서 불리는가"를 타입에 적어야 한다. Cyber는 그 표기를 요구하지 않고, 실행 때 분기 하나를 비용으로 낸다.
- 메시지가 'Spawned thread panicked: '로 시작하는 것은 panic이 스레드에서 끝나고 `await`가 main에서 새 panic을 내기
  때문이다. 그래서 trace는 `await` 자리만 가리키고 `add`의 줄은 없다.
- `bump`가 통과한다는 것이 안전하다는 뜻은 아니다. 힙이 관여하지 않아 메모리가 깨지지 않을 뿐, 두 스레드가 함께
  `COUNT += 1`을 하면 읽기와 쓰기 사이에 끼어들 수 있다. 이 예제는 `await`로 순서를 세워 두었다. 0.5.14에서는 `core`의
  줄 번호만 다르다(6500).

## 5. 소스 읽기 지도

1. `src/vm.h:66` ~ `69`, `:71` ~ `240`, `:782` ~ `875`: 프레임 상수, opcode 표, C `Thread`, `ZThread` · `ZVM`,
   `ResultCode`.
2. `src/vm.c:274` ~ `400`: `ipow`, `sextBits` · `fitsBits`, `panicStaticMsg`, `INT_OVF_BINOP`, `FIBER_SWITCH_OUT`,
   `RETURN`, `CHECKPOINT`.
3. `src/vm.c:460` ~ `680`: `execBytecode` 머리, `jumpTable`, `NEXT` · `CASE`, 두 레지스터 변수.
4. `src/vm.c:924` ~ `1110`: `JUMP`, `CHK_STK`, `CALL`, `CALL_HOST`(돌아온 뒤의 `stack` 재계산과 멈춤 검사 포함),
   `CALL_TRAIT`, `RET*`, `CALL_PTR`, `CALL_UNION`. 4.5절 그림을 손으로 다시 그린다.
5. `src/vm.c:1750` ~ `1935`: 시프트, `IDIV` · `IMOD` · `Pow`, overflow 검사 명령, `F2I`. `:2029`의 `GLOBAL_ADDR`.
6. `src/thread.zig:903` ~ `1000`: `handleExecResult`, `handleInterrupt`, `handleStop`, `resetStop` · `resetFuel`,
   `exec_auto`.
7. `src/thread.zig:1412` ~ `1590`: `growStackAuto`, `stack_panic`, `patchFiberPtrs`, `growStackPrecise`,
   `ensureTotalStackCapacity`. 그리고 `src/thread.zig:165`(`patch_frame_ptrs`), `:285`(`get_ptr_layout`). 레이아웃을
   만드는 쪽은 `src/mir_bc.zig:2291`(`setSiteLayout`)과 `src/bc_emit.zig:1399`(`push_site_ptr_layout`).
8. `src/thread.zig:45` ~ `110`, `:312` ~ `360`, `src/heap_value.zig:669`: `panic`, `freeHeapPages`,
   `destroyObject(fatal)`.
9. `src/thread.zig:1633` 이하와 `:1805` ~ `1900`: `unwindStack`, `prev_context`, `getFrame`, `FrameType`, `CallInfo`.
   `src/debug.zig:66`, `:97`, `:617`, `:706` ~ `745`, `:780`.
10. `src/lib.zig:101` ~ `110`, `:465` ~ `510`: `cl_thread_interrupted`, `cl_vm_add_cleanup`, `cl_vm_interrupt`,
    `cl_vm_set_fuel`, `cl_vm_set_memory_limit`, `cl_vm_memory_used`, `cl_vm_set_stack_limit`. `src/mem_account.zig`
    전체(127줄).
11. `src/vm.zig:567` ~ `620`, `:653` ~ `760`, `:795` ~ `930`, `:1356` ~ `1420`: `runCleanups` · `runThreadCleanups` ·
    `stopSpawnedThreads`, `finishExec` · `checkCycles` · `failExec`, `eval`, `prepEval`, `exec_bytecode`, `zAwait`.
12. `src/string.zig:137` ~ `176`, `:310` ~ `340`: F-160 수정 지점과 `indexOf`.

읽다가 막히면 `cyber compile x.cy`로 그 명령이 어떤 소스에서 나오는지 먼저 본다. 이 장의 0.4.2 판 시절과 달리 덤프의
피연산자는 이제 믿어도 된다(F-62, 2026-11-06 `ca4ea5b8`).

## 6. 실험

모든 `.cy` 예제는 0.5.13 macOS 바이너리로 다시 돌렸다. stdout 뒤에 stderr를 이어 붙이고 마지막 줄에 종료 코드를 적었다.
고친 것은 경로의 접두를 지운 것뿐이다.

Linux musl 바이너리로도 다시 돌린 것은 E1, E3, E8, E9이고 출력이 같았다. 다만 컨테이너에서는 stdout이 블록 버퍼링이라
E1의 panic이 `print` 줄보다 먼저 보인다. 그 밖의 예제의 Linux 결과는 0.5.10 판에서 같았다는 기록뿐이다.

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
1 << 64 = 0
r64 wrap = 0x8000000000000000
panic: Integer overflow.

a2_ovf.cy:12:7 main:
print(max + 1)
      ^
rc=1
```

출력에서 읽을 수 있는 의미는 다음과 같다.

- `/`는 0 쪽으로 자르고, `% -1`은 0이다.
- `>>`는 논리 시프트다.
- `1 << 64`는 0.5.11부터 `0`이다. 같은 파일을 0.5.10 빌드로 돌리면 `1`이다. 횟수가 64 이상인 C 시프트의 UB를 aarch64
  하드웨어가 mod 64로 처리한 결과였다(8절 1번).
- raw는 감기고, `int`의 `+`는 panic이다.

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

0.4.2에서 같은 종류의 `i8 100 * 2`는 조용히 `-56`이었다. 이제 감김은 `wrapping_add`로만 얻는다.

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

core:753:17 Int.@init:
        i_64 := @floatToInt(float, x)
                ^
a5_f2i.cy:4:7 main:
print(int(idf(1e30)))
      ^
rc=1
```

이 장의 0.4.2 판이 관찰한 `1e30 → 9223372036854775807`(arm64의 포화 변환)은 C UB가 나타난 한 가지 모습이었다. 이제 두
아키텍처에서 같은 panic이다.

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

`const a = i8(127)` · `const z = a + i8(1)`도 같은 컴파일 오류다(2:11). `const z = (1 << 63) >> 1`은 논리 시프트라서
`4611686018427387904`다. 0.5.10의 매뉴얼은 이 결과와 어긋났고 0.5.11이 고쳤다(발견 D-1, 4.6절).

### E5. 깊은 재귀와 폭주 재귀 (`b1_deep.cy`, `b2_runaway.cy`)

```
fn sum(n int) -> int:
    if n == 0:
        return 0
    return n + sum(n - 1)
print(sum(1000000))
```

출력은 `500000500000`, rc=0이다. macOS에서 0.06 s가 걸렸고 최대 RSS는 95 MB였다(`/usr/bin/time -l`). 0.5.10 판의 Linux
기록은 0.07 s, 89 MB였다(다시 재지 않음).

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

macOS에서 0.23 s가 걸렸고 최대 RSS는 377 MB였다. 0.5.10 판의 Linux 기록은 0.28 ~ 0.31 s, 358 MB다(다시 재지 않음).
출력은 262줄이고 0.5.10 판과 줄 단위로 같은 모양이다. 0.4.2에서 같은 프로그램은 1초에 RSS 4.5 GB까지 자라다 `alarm`에
죽었다.

omitted 앞뒤로 40줄씩 찍힌다. `trace_edge_frames`는 compact frame 20개인데, 재귀 한 단계가 인라인되어 있어 프레임 하나가
두 줄씩 찍히기 때문이다. `cyber compile`로 보면 `fn f`에는 `call` 하나, `add_i16_ovf` 넷, `ret` 둘이 있다.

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

`inner`와 `outer`가 인라인돼도 세 프레임이 다 나온다(`getInlineSite`). 호스트 함수 `panic('boom at the bottom')`을
`down(0)`에서 부르면 trace는 `c2_hostpanic.cy:3:9 down:`에서 시작하고 호스트 프레임 줄은 없다. `CALL_HOST`의
`RETURN(RES_PANIC)`이 `t->c.pc/fp`를 VM 프레임으로 덮어쓴 뒤 unwind가 시작되기 때문이다.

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

출력은 `200042`, `42`, rc=0이다. `f(200000)`은 `call_ptr`이고 그 아래 재귀가 스택을 여러 번 옮긴다. 인자 `p`(via_ptr
프레임)와 main의 `p`가 모두 보정됐다.

이동이 실제로 일어났는지는 이 예제가 직접 보이지 않는다. 그것은 저장소 테스트
`src/test/functions/stack_grow_ptr_patch.cy`가 맡는다. 이 테스트는 같은 구조로 2만 프레임에서의 이동에
기댄다(`src/behavior_test.zig:301`에 등록, 0.5.13 behavior 시험 통과). 수정 전에는 `-6148914691236497205`(`0xAAAA…`
계열)를 읽었다(결정 문서).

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
core:6783:12 Generator.next:
    return @gen_next(self.*)
           ^
c5_genpanic.cy:7:7 main:
while g.next() |v|:
      ^
rc=1
```

0.4.2에서는 'incorrect alignment'로 호스트가 죽었다. 그때의 unwind는 gen 프레임의 callinfo 위치를 `ret_size == 1`로
가정했고, 지금은 `FrameInfo.prev_context()`를 쓴다. 0.4.2의 `#[generator]` 속성은 이제 'The `#[generator]` attribute was
replaced by `generator fn`.' 파스 오류다.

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

0.4.2에서는 `<host>: stack_trace` 줄이 있었고 바깥 두 프레임(`inner(2)`, `main`)이 빠졌다. 이제 가장 안쪽 호스트
프레임만 빼고 나머지가 모두 나온다.

### E11. 임베딩: fuel, interrupt, stack limit, memory limit (`host.c`)

`adade453`의 `libcyber.a`(ReleaseSafe, macOS)에 링크한 C 호스트다. 핵심만 싣는다. `print`의 출력을 보려면
`cl_vm_set_printer`로 printer를 걸어야 한다. 라이브러리의 기본 printer는 아무것도 찍지 않는다.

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

다음은 0.5.13 macOS의 출력이고, 0.5.10 판의 출력과 줄 단위로 같다. 그 판은 Linux에서도 같았다. 이번에 Linux 호스트는
다시 만들지 않았다.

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
memory used: grew by less than 256 KiB after the panic (114394 bytes)
rc=0
```

출력은 이렇게 읽는다.

- 루프: `cyber compile`로 보면 `print(i)`가 main에 인라인되어 `call_host int_fmt` · `prints_`만 남고, 여기에는 검사점이
  없다. 반복마다 검사점은 역방향 `jump` 하나다. 5개가 통과한 뒤 여섯째에서 멈추므로 `print`가 6번 돈다. 이 장의 0.4.2
  판에서 Q6이 실행하지 못했던 "N번 통과, N+1번째에서 멈춤"을 실행으로 확인한 것이다.
- 재귀: 인라이너가 `f`를 호출자에 한 단계 펼친다(`cyber compile`로 확인). main은 `f(0)`의 본문을 품고 `call f(1)`을
  낸다. `fn f`는 자기 본문 뒤에 `f(n + 1)`의 본문을 품고 `call f(n + 2)`를 낸다. 인라인된 사본의 `print`는
  `call core.to_print_string`이라 검사점이 있고, 원래 본문의 `print`는 `call_host int_fmt`라 검사점이 없다. 그래서
  검사점의 순서는 다음과 같다.
  1. main의 `to_print_string`. 0을 출력한다.
  2. `call f(1)`.
  3. `f(1)` 안의 `to_print_string`. 1은 host 경로로 이미 출력했고, 여기서 2를 출력한다.
  4. `call f(3)`.
  5. `f(3)` 안의 `to_print_string`. 3은 같은 식으로 이미 출력했고, 여기서 4를 출력한다.
  6. `call f(5)`. 앞의 다섯은 통과하고 여기서 멈춘다.

  실제 `call f`는 셋뿐이다. 같은 `print(n)`이 문맥에 따라 다른 fuel을 쓴다(4.9절의 결정성 논의).
- `while: pass`: 오프셋 0인 점프도 검사점으로 만든 F-208 수정으로 fuel과 interrupt 둘 다 듣는다.
- 한도에 걸린 eval 뒤에도 같은 VM이 계속 돈다.

이 장의 0.4.2 판에서는 `os.cmd`의 중단도 넣으려 했으나, 이 호스트의 기본 모듈 로더에 `os`가 없어 뺐다. 0.5.13에서도
`use os`는 'CompileError: Failed to load the module `os`.'다(실행 확인). 이 실험에 없는 두 경로는 저장소의 테스트가
덮는다. [판독]

- `os.cmd`의 중단: `src/cli.zig:646`의 "cl_vm_interrupt stops a running os.cmd and its programs."
- 0.5.13의 C 콜백 안 멈춤: `src/cli.zig:808`의 "A stop in a C callback returns zeroes to C and stops the eval when the C
  call returns."

### E12. 성능

결과는 4.13절의 표다. 측정 명령은 `hyperfine -N -w 3 -r 20 'cyber X.cy'`와 `med.sh 15 cyber X.cy`(`time:` 줄의
중앙값)다. 0.5.10 판은 Linux에서 본문 시간을 재지 못했다. 그 측정에서 부수적으로 발견한 결함, 곧 `os.now()`가 musl이나
FFI 없는 빌드에서 panic하는 결함(D-3) 때문이었다. 그 결함은 0.5.13에도 있다.

### E13. 해 볼 것

1. E11의 루프를 `print(i)` 대신 `print('%{i}')`로 바꾼다. fuel 5에서 몇 줄이 찍히는지 보고, `cyber compile`의
   `--start`에서 `call`이 몇 개인지와 대응시킨다.
2. `cl_vm_set_memory_limit`을 `cl_vm_memory_used(vm)`보다 낮게 두고 할당 없는 스크립트가 도는지 본다(결정 문서 결정 4).
3. `zig cc -S -O2 -DCGOTO=1 -DTRACE=0 src/vm.c`(첫머리 주석의 명령)로 `Code_MulOvf`와 `Code_MUL` 핸들러를 비교해
   overflow 검사의 명령 수를 센다.

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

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
| 0.5.11 `dfbb595d` | 죽은 코드 삭제: `vm.h`의 NaN-boxing 매크로, `value.zig`의 없는 메서드를 부르던 함수, `prepThrowError`, `SAVE_STATE` · `RESTORE_STATE`(D-2). 매뉴얼의 컴파일 타임 정수 서술을 고침(D-1) | `docs/releases/0.5.11.md` |
| 0.5.11 `360a947d` | 시프트 횟수가 폭 이상이면 `<<` · `>>`는 0, `asr`은 부호. cte도 같다(O-22, D-5) | `docs/releases/0.5.11.md` "시프트 횟수가 폭 이상일 때의 값" |
| 0.5.11 `544fcbab` | 새 opcode `GLOBAL_ADDR`: spawn 스레드가 힙 값을 든 전역 변수를 쓰면 panic(N-2, O-1 · O-2) | 4.14절, `project_spawn_globals.md` |
| 0.5.11 `3217b991` | `CHK_ERR_SET`을 함수 값이나 trait를 거친 `#[bind]` 호출에도 적용(O-15) | 08장 |
| 0.5.11 | 표준 모듈 extern의 지연 바인딩과 내장 트램펄린(시작 때 TinyCC 없음), `net` 대기를 100 ms씩 끊어 interrupt를 봄, CLI 메인 스레드의 네이티브 스택 16 → 64 MiB(깊은 식의 컴파일용) | `docs/releases/0.5.11.md` |
| 0.5.12 `c6c4e671`까지 | 코드 생성이 트리 IR → MIR → 바이트코드로 바뀜. VM 명령 집합과 호출 규약은 그대로이고, 레지스터 배정과 포인터 레이아웃을 만드는 쪽이 `mir_bc.zig`로 옮겨 감. 스택 이동 보정의 결함 셋(N-86 · N-89 · N-95), wasm32의 4바이트 포인터 비교(`36e4439c`, `dee91285`) | `docs/releases/0.5.12.md`, `project_mid_ir.md`, 04장 |
| 0.5.13 `e76d3d18` | 시작 전 fiber의 뿌리 프레임(base 없음)에서 스택을 키울 때의 crash(N-100) | 시험 `concurrency/fiber_entry_stack_grow.cy` |
| 0.5.13 `391697a3` | C 콜백 안에서 스택 성장, panic, 멈춤이 안전해짐: `CALL_HOST`의 `stack` 재계산과 호출 뒤 멈춤 검사, 걷기가 호스트 프레임을 지남(N-77 · N-108) | `docs/releases/0.5.13.md` |
| 0.5.13 `76942dd2` | spawn 스레드의 panic이 그 스레드가 등록한 호스트 정리를 부름(`runThreadCleanups`, N-59) | 4.8절 |
| 0.5.13 뒤 `79662d1f`, `f3dd45bc` | 전역 변수를 선언 역순으로 소멸하고, 소멸한 전역 변수를 쓰면 panic(N-134), 순환 panic이 힙을 쓸기 전에 spawn 스레드를 멈춤(N-124). 0.5.13에서는 둘 다 열려 있다 | 4.8절, `docs/releases/0.5.14.md` |

방향은 일관된다. 0.4.x 전반은 "호스트를 죽이는 경로"(F-03, F-11, F-40, F-41, F-220)와 "조용히 틀린 값"(F-10, F-82,
F-160)을 닫았다. 0.4.x 후반 ~ 0.5.x는 그 위에 의미를 정했다(overflow, float 변환, 오류 집합 검사, 시프트 횟수).

VM 구조 자체(dispatch, 프레임, `RETURN(code)` 탈출)는 0.4.2와 같다. 0.5.11 ~ 0.5.13의 변화도 이 틀 안이다. 코드 생성기가
통째로 바뀐 0.5.12에서도 `vm.c`의 변경은 wasm32 포인터 비교 몇 줄이었고, 0.5.10 → 0.5.13 사이 `vm.c`는 2051줄에서
2073줄이 됐을 뿐이다. 바뀐 것은 VM의 가장자리다. 곧 스레드와 전역 변수(`GLOBAL_ADDR`), 호스트 호출의
재진입(`CALL_HOST`), 종료 경로(정리, 순환 panic, 전역 변수의 소멸 순서)다.

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 시프트 횟수(닫힘, 0.5.11, O-22). 0.5.10까지 `LSL` · `LSR`은 횟수를 `right & 0xff`로 자르고 C `<<` · `>>`를 그대로
   썼다. 횟수 64 ~ 255는 C에서 정의되지 않고, 옛 E1의 `1 << 64 = 1`은 aarch64의 mod 64 동작이었다.

   0.5.10 판은 이 의미를 어떻게 정할지를 연구 질문으로 남겼다. Zig처럼 횟수 타입을 `u6`로 제한하는가, Java처럼 `& 63`을
   의미로 정하는가, Rust처럼 debug에서 panic하고 release에서 mask하는가. 0.5.11은 Go의 답을 골랐다. 횟수가 폭 이상이면
   `<<` · `>>`는 0이고 `asr`은 부호만 남으며, 음수 횟수는 큰 횟수다(`src/vm.c:1750` ~ `1772`, 매뉴얼
   `docs/docs.md:604`).

   아래는 `o22_shift.cy`를 두 빌드로 돌린 결과다. [실행] 식은 차례로 `1 << 64`, `-1 >> 64`, `1 << 255`, `1 << 256`,
   `1 << -1`, `(-1).asr(64)`, `1 << 63`이다. `ct`는 `const`로 평가한 `1 << 64`, `(-1) >> 64`다.

   ```
   0.5.13   rt: 0 0 0 0 0 -1 -9223372036854775808      ct: 0 0
   0.5.10   rt: 1 -1 -9223372036854775808 1 -9223372036854775808 -1 -9223372036854775808      ct: 1 -1
   ```

   0.5.10의 줄은 UB가 실제로 무엇을 냈는지의 기록이다. 횟수 255와 −1은 mod 64로 63이 됐다. 같은 `rt` 식 일곱을 배포
   Linux x86_64 바이너리로 돌려도 두 버전 모두 위의 줄과 같다 [실행]. 고치기 전의 값이 aarch64 · x86_64 모두 횟수 mod
   64였다는 0.5.11 릴리스 노트의 서술과 맞는다.

   남은 것은 "부호 있는 `>>`는 논리 시프트"(`docs/docs.md:590`이 명시)라는 선택이다. 이것은 결함이 아니라 의미다.
2. 검사점 배치의 충분조건. 현재 불변식은 "모든 루프는 오프셋 <= 0인 `JUMP`를 지나고 모든 재귀는 `CALL` 계열을
   지난다"이다. 빈 `while:`이 검사점을 건너뛴 F-208은 이 불변식이 명령의 의미가 아니라 오프셋의 부호에서 추론되었기
   때문에 샜다.

   구조적 대안은 back-edge 전용 opcode(`LOOP`)를 두어 코드 생성기가 루프에만 내게 하는 것이다. 0.5.12의 MIR 코드
   생성기는 뒤로 뛰는 점프를 내는 함수를 따로 뒀다(`Chunk.pushJumpBackTo`, `src/chunk.zig:796`). 그러나 내는 명령은
   여전히 같은 `JUMP`이고 VM은 오프셋의 부호로 판단한다. CPython은 3.11부터 `JUMP_BACKWARD`로 이것을 분리했고, eval
   breaker 확인이 그 명령에 붙어 있다. Lua 5.4는 수치 `for`에만 전용 `OP_FORLOOP`를 두고 `while`은 음수 오프셋의
   `OP_JMP`라 Cyber와 같은 처지다.

   또 호스트 함수가 VM을 다시 부르는 경로(`callFunc3`, `src/thread.zig:813`)의 재귀는 `CALL_HOST`에 검사점이 없어 안쪽
   `CALL`에서만 잡힌다. 0.5.13은 그 안쪽에서 멈춘 요청을 바깥 `CALL_HOST`가 돌아오자마자 이어받게 했다(4.5절).
3. panic의 의미. sweep은 이중 해제가 없고 빠르지만 스크립트 소멸자를 돌리지 않는다. 호스트 자원은 `cl_vm_add_cleanup`에
   기댄다. 스크립트가 직접 연 자원(소멸자로 닫히는 `File`류)이 panic 경로에서 닫히는지는 표준 라이브러리 구현에 달려
   있다. 같은 eval에서 cancel은 소멸자를 돌리고 panic은 돌리지 않는다. 이 비대칭을 문서가 사용자에게 어떻게 약속하는지가
   열려 있다. 0.5.13은 정리의 소유를 스레드 단위로 나눴지만(N-59) 이 비대칭은 그대로다.

   종료 경로에는 결함이 이어졌다. 0.5.13에는 다음 셋이 열려 있다.

   - 순환 panic이 나도 아직 돌고 있는 spawn 스레드를 멈추지 않는다(N-124, 4.8절, 0.5.13 뒤 고침).
   - 전역 변수의 소멸 순서에 결함이 있다(N-134, 4.8절, 0.5.13 뒤 고침).
   - `stopSpawnedThreads`가 스레드를 기다리는 동안 온 `cl_vm_interrupt` 요청을 지운다(N-139, `src/vm.zig:613` ~ `617`,
     판독). 플래그를 0 → 2로 바꾸는 데 성공했으면 기다린 뒤 값을 보지 않고 0으로 되돌리므로, 그 사이 호스트가 쓴 1이
     사라진다. eval이 이미 panic으로 끝나는 중이라 영향은 작다.

   "panic 중 panic"은 여전히 `std.debug.panic("Panic during unwinding. TODO: Abort.")`으로 호스트를
   끝낸다(`src/thread.zig:921`). C 콜백 안의 panic도 C 프레임을 되감을 수 없어 보고를 찍고 프로세스를 종료 코드 1로
   끝낸다(0.5.13, N-108). 이때 임베딩 호스트도 끝난다.
4. fuel의 결정성 범위(4.9절, E11). 인라인 결정과 lazy body가 fuel 소비를 바꾼다. 0.5.12의 MIR 전환에서 E11의 수는 바뀌지
   않았지만 그것은 관찰이지 계약이 아니다. 에이전트 재현성을 위해 fuel을 "검사점 수"가 아니라 "소스 수준 사건 수"(반복,
   사용자 함수 호출)로 정의할 수 있는가. 인라이너가 인라인된 호출 자리에 fuel 감소만 남겨 검사점을 보존하면 가능하지만
   비용이 든다.
5. `ptr_table` 의존. 스택 이동의 정확성이 컴파일러 표의 완전성에 걸려 있고, 그 표는 이동이 일어날 때만 시험된다. 0.5.10
   판이 "재현되지 않은 위험"으로 적은 C 콜백 재진입 아래의 이동은 실제 결함으로 드러나 0.5.13에 닫혔다(N-77). 0.5.12의
   MIR 전환 중에도 결함 셋이 더 나왔다(N-86 · N-89 · N-95, 4.7절). 0.4.2 뒤 아홉 번째까지 온 셈이다. 결정 문서
   `project_stack_ptr_patch.md`의 "남은 것" 절은 아직 0.5.10 시점의 서술(`callFunc2`, `genCallExternPtr`,
   `src/bc_gen.zig`)이라 갱신이 필요하다.

   남은 후보 하나는 재현되지 않았다. `Thread.callFunc`(`src/thread.zig:794`)는 인자 자리를 위해
   `ensureTotalStackCapacity` → `growStackPrecise`를 부를 수 있다. 이때 `growStackPrecise` 머리의
   `switch (self.c.pc[0].opcode())`가 `chk_stk` · `gen_next` · `gen_end`가 아닌 pc에서 `unreachable`에 닿을 수
   있다(`src/thread.zig:1503` ~ `1507`. 판독, HANDOFF의 후보).

   결정 문서도 테스트도 다루지 않은 대안이 있다. 가상 메모리를 예약해 스택을 고정 주소에 두는 방식이다. 상한이 이미
   있으므로 128 MiB 예약은 64비트에서 싸다. wasm32에는 쓸 수 없다.
6. 메모리 한도의 정확도. `fits`와 할당이 원자적이지 않고, 컴파일 단계와 호스트 함수의 할당은 막지 않는다. 한도는 "넘으면
   panic"이 아니라 "다음 성장에서 panic"이므로 상한이 엄격하지 않다. 측정한 초과는 여유의 절반 이하다(결정 문서).
7. 아키텍처별 의미 차이를 남기지 않는 방법. F-160(AVX2 asm), F-220(`idiv`), F-222(`cvttsd2si`류)는 모두 "한
   아키텍처에서만 드러나는 결함"이었고 지금은 모두 닫혔다. 1번의 시프트도 C의 UB에 기댔지만, 고치기 전의 값은 aarch64와
   x86_64에서 같았다. 6절의 실험은 aarch64에서 돌렸고, E1 · E3의 프로그램과 E2의 `int.min / -1`은 배포 Linux x86_64
   바이너리로도 같은 출력을 확인했다 [실행]. x86_64 CI에서 behavior 테스트가 도는 것이 현재의 방어선이다.
8. 죽은 코드. `vm.h`의 NaN-boxing 매크로, `value.zig`의 없는 메서드를 부르는 함수들, `runtime.zig`의 `prepThrowError`,
   `SAVE_STATE` · `RESTORE_STATE`는 0.5.11이 지웠다(D-2 닫힘). 남은 것은 컴파일되지 않는 `switch` 경로 하나다(D-4, S-1).
   Zig의 lazy analysis 덕에 "컴파일된다"가 "옳다"를 뜻하지 않는다는 교훈은 그대로다. C 쪽 `#else` 분기도 같은 처지여서,
   아무도 빌드하지 않는 분기는 깨진 채 남는다.
9. debug sym 조회는 선형이다(`src/debug.zig:97`). panic 비용이 함수 수에 비례한다. 에이전트 루프에서 panic이 잦은
   스크립트라면 측정할 가치가 있다.
10. segfault 처리기의 2차 panic(S-3, 열림). VM이 잘못된 주소를 읽으면 처리기가 'Segmentation fault at address 0x8'을
    찍은 뒤 'panic: integer does not fit in destination type'이 한 번 더 난다. 그래서 호스트가 종료 코드로 원인을 가르기
    어렵다. `s3_segv.cy`(`p := as[Ptr[int]] 8`, `print(p.*)`)를 돌린 결과는 다음과 같다. [실행]

    - macOS: 종료 134(SIGABRT).
    - Linux musl: 같은 두 줄 뒤 종료 139.
    - 배포 Linux x86_64(glibc) 바이너리: 종료 134.

    4.8절의 N-124 재현도 같은 2차 panic으로 끝난다.

### 8.1 이 장에서 찾은 문서 불일치와 결함 후보

| 번호 | 내용 | 근거 | 성격 |
|---|---|---|---|
| D-1 | 0.5.10의 매뉴얼이 컴파일 타임 평가에서 "an integer wraps at its width"라고 적었다. 0.5.0부터 부호 있는 정수의 넘침은 'Integer overflow.' 컴파일 오류다 | 실험 E4(`int`, `i8` 둘 다) | 문서 불일치. 닫힘(0.5.11): `docs/docs.md:7213`이 부호 있는 정수는 컴파일 오류, raw 정수는 wrap이라고 적는다 [실행 + 매뉴얼 판독] |
| D-2 | NaN-boxing 잔재: `vm.h`의 매크로, `value.zig`의 "NaN tagging" 주석과 없는 `isFloat`를 부르는 함수 셋, `runtime.zig`의 `prepThrowError`, `vm.c`의 `SAVE_STATE` · `RESTORE_STATE` | `rg` 사용처 조사 | 죽은 코드. 닫힘(0.5.11 `dfbb595d`): 0.5.13 소스에서 그 이름이 0건 [실행: `rg`] |
| D-3 | musl 타깃은 FFI가 기본으로 꺼져 `os.now()`가 'Calling an extern function requires FFI, which this build disables (-Dffi=false).' panic이다. Linux에서 `clock_gettime`을 extern으로 부르기 때문이다(`src/std/os.cy:1481`). 배포 바이너리(gnu)에는 해당하지 않는다 | `os_now.cy`(`print(os.now()! > 0)`)를 0.5.13 musl 바이너리로: panic · 종료 1. macOS는 `true` | 기능 공백. 열림(S-2) [실행] |
| D-4 | `-DCGOTO=0`(switch dispatch) 경로가 여전히 컴파일되지 않는다(`src/vm.c:658` `goto beginSwitch` 뒤 세미콜론 누락) | `zig cc -fsyntax-only -DCGOTO=0 -Isrc src/vm.c`: `src/vm.c:679:9: error: expected ';' after goto statement` | 잠재 결함. 열림(S-1) [실행] |
| D-5 | 0.5.10까지 `LSL` · `LSR`이 64 ~ 255의 시프트 횟수를 C UB 그대로 썼다(`right & 0xff`) | 8절 1번, E1 | 이식성 결함. 닫힘(0.5.11 `360a947d`, O-22): 폭 이상이면 `<<` · `>>`는 0 [실행: 0.5.13과 0.5.10 비교] |
| D-6 | segfault 처리기가 주소를 찍은 뒤 2차 panic 'integer does not fit in destination type'으로 끝난다 | 8절 10번 `s3_segv.cy`: macOS 134, Linux musl 139 | 진단. 열림(S-3) [실행] |

## 9. 이해도 확인 Q&A

### Q1. 정적 타입 인터프리터가 태그를 지워서 얻는 것과 잃는 것을, Cyber 코드의 구체적인 지점으로 말하라.

얻는 것은 둘이다. 명령에 태그 검사가 없다. `Add`는 로드 둘, 덧셈, 저장으로 끝난다. 그리고 큰 값을 박싱 없이 여러 슬롯에
펼친다(`str` 3슬롯, `MOV_N`).

잃는 것은 슬롯의 의미다. 런타임은 슬롯에 무엇이 들었는지 모른다.

- 스택 이동은 `ptr_table`(`push_site_ptr_layout`)에, panic 정리는 힙 페이지 순회에 기댄다. 표의 누락이나 오류가 곧
  메모리 오류다(F-10, F-156 ~ F-159, 0.5.12의 N-86 · N-89 · N-95).
- 좁은 정수의 위쪽 비트가 미정이라는 규약이 생기고, 그것을 어긴 명령이 조용히 틀린다(F-82).
- 디버깅 도구도 값을 스스로 출력할 수 없다. 덤프는 타입 정보를 따로 읽어야 한다.

### Q2. `AddOvf`가 64비트 `__builtin_add_overflow`만으로 충분하지 않은 이유는?

`i8` · `i16` · `i32`도 같은 64비트 레지스터와 같은 명령을 쓰기 때문이다. 64비트 연산은 `i8` 범위를 넘어도 넘치지
않으므로 `fitsBits(res, bits)`로 폭 검사를 따로 해야 한다. 또 입력의 위쪽 비트가 정의되지 않았으므로(`a + a`의 결과가
그대로 다음 연산에 들어올 수 있다) `sextBits`로 먼저 정규화해야 한다. 정규화 없이 64비트 값을 그대로 더하면 이전 연산의
쓰레기 비트가 overflow 판정을 바꾼다.

### Q3. Rust는 release에서 wrap을 기본으로 둔다. Cyber가 항상 검사하는 선택을 비용 모델로 정당화하라. 반론도 하나 들라.

네이티브 코드에서 overflow 검사는 덧셈 하나에 분기 하나를 더하고 벡터화를 막아 상대 비용이 크다. 인터프리터에서는
명령마다 dispatch(간접 분기), 피연산자 로드, 결과 저장이 이미 있어 검사가 더하는 몇 명령의 상대 비용이 작다. 측정에서도
fib와 for의 본문 시간은 0.4.3 → 0.5.10 사이에 1 ms 안팎의 차이밖에 없었다.

반론은 이렇다. 인라이너와 레지스터 할당이 더 좋아져 dispatch 비용이 줄면(superinstruction, JIT) 검사의 상대 비용은
커진다. 또 `s += 1` 하나가 4단위에서 5단위가 되어 함수 본문 크기 한계(점프 오프셋 32767단위, F-09)에 더 빨리 닿는다.

### Q4. `cl_vm_interrupt`를 부른 뒤 VM이 멈추기까지의 최악 지연을 경로별로 나열하라.

1. 바이트코드만 도는 경우: 다음 검사점까지다. 검사점 없는 직선 코드의 길이는 함수 본문 크기(점프 거리 한계)로 묶이지만,
   그 안의 명령 하나가 오래 걸릴 수 있다(`CMP_STR`의 긴 비교, `memcpy`류).
2. 호스트 함수 안: 호스트가 `cl_thread_interrupted`를 보는 주기다. 보지 않으면 무한이다. `net`의 소켓 대기는 100
   ms다(0.5.11). 호스트 함수가 C 콜백으로 돌린 VM 함수 안에서 멈추면 콜백이 C에 0을 돌려주고, 바깥 eval은 그 C 함수가
   돌아와야 멈춘다(0.5.13).
3. spawn 스레드 `await`: worker 풀의 progress 알림으로 즉시 깨어난다.
4. timer 대기와 `time.sleep`: 100 ms 단위다.
5. panic unwind 중: sweep이 끝날 때까지다. 힙 크기에 비례한다.

### Q5. fuel 5에서 E11의 루프는 6줄, 재귀는 5줄을 찍었다. 각 검사점을 세어 설명하라. 같은 소스가 다른 빌드에서 다른 수를 찍을 수 있는가?

루프는 6줄이다. `print(i)`가 인라인되어 `call_host`만 남으므로 반복당 검사점은 역방향 `jump` 하나다. 1번째 반복은 print
뒤에 검사점을 통과하고 fuel이 4 남는다. 5번째 통과 뒤에는 fuel이 0이다. 6번째 반복은 print를 한 뒤 6번째 검사점에서
`--fuel < 0`이 되어 멈춘다.

재귀는 5줄이다. `f`가 호출자에 한 단계 인라인되어 `call f`는 두 단계에 한 번이고, 인라인된 사본의 print만
`call to_print_string`(검사점)이다. 검사점은 다음 순서로 온다.

1. main의 `to_print_string`. 0을 출력한다.
2. `call f(1)`.
3. `f(1)` 안에서 1을 host 경로로 찍은 뒤의 `to_print_string`. 2를 출력한다.
4. `call f(3)`.
5. `f(3)` 안에서 3을 찍은 뒤의 `to_print_string`. 4를 출력한다.
6. `call f(5)`. 여기서 멈춘다.

줄 수가 5인 것은 검사점 다섯이 호출 다섯에 대응해서가 아니다. `to_print_string` 셋과 `call f` 둘이 우연히 그렇게 맞은
것이다.

다른 빌드에서는 다를 수 있다. 인라이너의 판단, core의 `print` 구현, lazy body 범위가 바이트코드를 바꾸면 검사점 수가
바뀐다.

### Q6. panic 뒤에 같은 VM을 다시 쓸 수 있는 근거를 세 가지 메커니즘으로 말하라.

1. `freeHeapPages`가 스레드 힙의 모든 객체를 `fatal` 모드로 해제하고 `releaseFreePages`가 페이지를 돌려준다. 남는 힙
   상태가 없다.
2. `VM.eval`이 `error.Panic` · `error.Interrupted`로 끝난 main 스레드의 스택을 `resetStack`으로 511슬롯으로 줄인다. 다음
   eval의 `resetStop`은 interrupt를 지우고 fuel을 채운다.
3. panic 전에 `stopSpawnedThreads`가 worker를 멈춰 spawn 스레드가 해제된 힙에 쓰지 않게 하고, `runCleanups`가 호스트
   자원을 정리한다. 0.5.13에서 이 순서가 빠진 곳이 프로그램 끝의 순환 panic이었다(N-124, 0.5.13 뒤 고침).

남는 것은 컴파일 결과(청크, 타입, 함수)뿐이고, 그것은 다음 eval이 재사용한다. 예외는 `persist_main`의 지역 변수로,
panic과 함께 버려진다.

### Q7. `STATIC_ASSERT(sizeof(jumpTable) == (CodeEND + 1) * sizeof(void*))`가 지키는 것과 지키지 못하는 것은?

지키는 것은 개수다. 표의 항목 수가 opcode 수와 같다. 지키지 못하는 것은 순서다. 두 항목이 뒤바뀌어도 개수가 같으면
통과하고, 그 두 opcode는 서로의 핸들러로 dispatch된다.

지금은 사람이 순서를 맞추고 있다. 145개가 일치하는 것은 스크립트로 확인했다. 0.5.11이 `GLOBAL_ADDR`을 더할 때도 enum과
표 두 곳을 손으로 고쳤다. X-macro 하나에서 enum과 표를 함께 생성하면 구조적으로 막을 수 있다.

### Q8. Go의 contiguous stack과 Cyber의 성장형 스택은 포인터 보정의 정보원이 어떻게 다른가? 그 차이가 결함 발견에 미친 영향은?

Go는 GC가 쓰는 stack map(각 safepoint에서 어느 슬롯이 포인터인가)을 스택 복사에도 쓴다. GC가 늘 그 표를 시험하므로
누락이 빨리 드러난다. Cyber의 `ptr_table`은 스택 이동에서만 쓰이고, 이동은 제자리 `resize`가 실패할 때만 일어난다.

그래서 누락은 스택이 실제로 옮겨지는 깊이와 그 지점의 특정 호출 종류(간접 호출, cancel pad, wasm32의 4바이트 포인터)가
겹칠 때만 드러났다. F-10과 F-156 ~ F-159는 모두 별도 탐침으로 찾아졌다. 0.5.12에서 레이아웃을 만드는 코드를 MIR 쪽으로
다시 쓰자 같은 종류가 셋 더 나왔다(trait 객체의 수신자, `cunion` case, 부분 벡터). 0.5.13의 C 콜백 결함(N-77)은 표가
아니라 걷기와 VM 루프의 지역 변수가 옛 스택을 쥐고 있던 경우였다.

### Q9. F-208과 F-160은 서로 다른 계층의 결함이다. 공통된 설계 교훈을 하나로 말하라.

둘 다 "불변식을 구현 세부에서 추론했다"는 결함이다.

- F-208은 "모든 루프는 검사점을 지난다"를 "역방향 점프의 오프셋은 음수다"에서 추론했고, 오프셋 0이 빠졌다.
- F-160은 "SIMD 경로는 스칼라 경로와 같은 값을 낸다"를 한 아키텍처(aarch64)의 테스트에서 추론했고, AVX2 asm이 빠졌다.

처방도 같은 꼴이다. 불변식을 의미 단위로 표현하고(back-edge 명령, 아키텍처별 벡터 크기를 모두 도는 테스트) 모든 경로가
그 단위를 지나게 한다.

## 10. 참고

논문 · 문서

- J. R. Bell, "Threaded Code", Communications of the ACM 16(6), 370 ~ 372, 1973.
- R. B. K. Dewar, "Indirect Threaded Code", Communications of the ACM 18(6), 1975.
- M. A. Ertl, D. Gregg, "The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level
  Parallelism 5, 1 ~ 25, 2003. https://jilp.org/vol5/v5paper12.pdf
- D. Gudeman, "Representing Type Information in Dynamically Typed Languages", TR 93-27, Department of Computer Science,
  University of Arizona, 1993-10. 2.6.1절 "Using IEEE NaN Codes".
  https://www.cs.arizona.edu/sites/default/files/TR93-27.pdf
- S. Peyton Jones, J. Launchbury, "Unboxed Values as First Class Citizens in a Non-Strict Functional Language", FPCA 1991.
- W. Dietz, P. Li, J. Regehr, V. Adve, "Understanding Integer Overflow in C/C++", ICSE 2012.
  https://users.cs.utah.edu/~regehr/papers/overflow12.pdf
- M. Feeley, "Polling Efficiently on Stock Hardware", FPCA 1993(Copenhagen).
- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "The Implementation of Lua 5.0", Journal of Universal Computer
  Science 11(7), 2005.
- Rust RFC 560 "Integer overflow". https://rust-lang.github.io/rfcs/0560-integer-overflow.html Zig Language Reference의
  "Integer Overflow". Swift 언어 문서의 overflow operators.
- Wasmtime 문서 "Interrupting Wasm Execution". https://docs.wasmtime.dev/examples-interrupting-wasm.html
- JEP 312 "Thread-Local Handshakes"(JDK 10). https://openjdk.org/jeps/312 (JEP 본문은 이 검증에서 열지 못했고, 구현 이슈
  JDK-8189941과 A. Shipilëv, "JVM Anatomy Quark #22: Safepoint Polls"의 서술을 따랐다)
- CPython 3.14 What's New, "A new type of interpreter"(`--with-tail-call-interp`).
  https://docs.python.org/3.14/whatsnew/3.14.html
- Go 1.3 Release Notes(contiguous stacks, 2014) https://go.dev/doc/go1.3, Go 1.4 Release Notes(초기 스택 2048바이트)
  https://go.dev/doc/go1.4

저장소

- 결정: `docs/decisions/project_vm_interrupt.md`, `project_stack_limit.md`, `project_stack_ptr_patch.md`,
  `project_memory_limit.md`, `project_c_mem_funcs.md`, `project_capi_alloc_failure.md`,
  `project_compile_alloc_failure.md`, `project_vm_validate.md`, `project_int_overflow.md`,
  `project_string_index_simd.md`, `project_startup_compile_cost.md`, `project_os_cmd.md`, `project_schedule.md`,
  `project_direction.md`, `project_mid_ir.md`, `project_spawn_globals.md`, `project_program_deinit_order.md`.
- 릴리스: `docs/releases/0.4.4.md`, `0.4.5.md`, `0.4.13.md`, `0.4.14.md`, `0.4.21.md`, `0.5.0.md`, `0.5.10.md`,
  `0.5.11.md`, `0.5.12.md`, `0.5.13.md`, `0.5.14.md`(N-124 · N-134).
- 발견 표: [10-findings-register.md](10-findings-register.md)(F-03, F-05, F-09, F-10, F-11, F-31, F-40 ~ F-42, F-61 ~
  F-63, F-82, F-156 ~ F-160, F-208, F-219, F-220, F-222. O-22, S-1 ~ S-3, 6절의 N-2 · N-59 · N-77 · N-86 · N-89 · N-95 ·
  N-100 · N-108 · N-124 · N-134 · N-139).
- 관련 장: [04-bytecode-gen.md](04-bytecode-gen.md)(MIR, 레지스터 배정, 인라이너, 점프 거리),
  [06-memory-ownership.md](06-memory-ownership.md)(힙 객체, retain · release, `@deinit`),
  [07-coroutines-concurrency.md](07-coroutines-concurrency.md)(generator · fiber 명령, cancel pad),
  [08-embedding-builtins-tests.md](08-embedding-builtins-tests.md)(C API, `CL_AWAIT`, capability 제한).
