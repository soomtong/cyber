---
aliases: [바이트코드 생성, MIR, mir_bc, bc_emit, register-based VM, 호출 규약, cancel pad]
tags:
  - study
  - cyber
  - bytecode
  - register-vm
  - codegen
  - mir
  - calling-convention
  - inlining
---

# 04. IR에서 바이트코드로: MIR, 레지스터 배정, 호출 규약, 인라인, 정리 경로

> 기준: Cyber 0.5.13, 커밋 `adade453`("Release 0.5.13", 2026-12-22). 소스 위치는 모두 이 커밋 기준이다.
> 대상 소스: `src/codegen.zig`(드라이버, 78줄), `src/mir.zig`(MIR 모델 · 출력기 · 검증기, 1,484줄),
> `src/mir_lower.zig`(트리 IR → MIR, 2,431줄), `src/mir_opt.zig`(주소 전달, 463줄), `src/mir_coalesce.zig`(레지스터
> 합치기, 704줄), `src/mir_bc.zig`(MIR → 바이트코드, 2,411줄), `src/bc_emit.zig`(방출기, 1,503줄),
> `src/inline_policy.zig`(인라인 정책, 223줄), `src/bytecode.zig`(명령 정의 · 길이 · 덤프 · 부가 표),
> `src/chunk.zig`(명령 푸시 · 점프 검사 · 디버그 심볼), `src/vm.c` · `src/vm.h`(명령 의미의 정답), `src/thread.zig` ·
> `src/debug.zig`(부가 표를 소비하는 쪽).
> 실행 환경: macOS aarch64에서 `adade453`을 빌드한 ReleaseSafe 바이너리(`Cyber 0.5.13-DEV build-0-local`)로 실행했다.
> MIR 덤프는 같은 커밋의 `-Dtrace=true` 빌드, 비교는 `c2e4dbd0`(0.5.10)의 ReleaseSafe 빌드로 했다. 6절의 실험은 Linux와
> x86_64에서 다시 돌리지 않았다. 4절의 "예제로 보기"는 0.5.13 배포 바이너리(Linux x86_64 glibc)로 돌린 것이다. 그 덤프는
> `cyber compile`의 출력에서 설명하는 함수만 발췌한 것으로, `nop32` 줄을 빼고, 생략한 곳을 `...`로 적고, `#` 뒤에 주석을
> 더했다(`exit=`가 없는 블록이 덤프다). "실행 확인"과 "코드 판독"을 구분해 적었다.
> 앞 장: [03. 의미 분석과 IR](03-sema-and-ir.md). 뒷 장: [05. VM 실행 루프](05-vm-runtime.md)가 이 장의 명령을 실행한다.
> 0.5.10 판과의 차이: 0.5.10까지는 `src/bc_gen.zig` 한 파일이 트리 IR을 걸으며 바로 명령을 냈다. 0.5.12에서 중간
> IR(MIR)을 거치는 경로가 기본이 됐고, 0.5.13에서 옛 경로를 지웠다(`docs/decisions/project_mid_ir.md`). 이 장의 4절은
> 지금 구조로 다시 썼고, 옛 구조는 4.3절 끝과 7.4절에 과거로 짧게 남겼다.

## 1. 한줄 요약

이 단계는 sema가 만든 트리 IR을 바이트코드로 바꾼다. 먼저 트리 IR을 함수마다 기본 블록의 CFG인 MIR로 낮추고, 이때
인라인도 한다. 이어서 지역 변수의 저장소 수명과 값의 간섭을 보고 fp 기준 슬롯 번호를 배정한 뒤, `u16` 단위의 선형 명령
배열로 편다. `call`은 호출자가 깔아 둔 인자 슬롯 위에 피호출자 프레임을 겹치는 호출 규약으로 낸다. 정상 경로 밖의
일(패닉 위치, 스택 이동 보정, fiber 취소 정리, 인라인 프레임 복원)은 전부 pc로 찾는 부가 표에 맡긴다.

## 2. 이 장이 다루는 설계 문제

바이트코드 생성기는 다섯 가지를 결정한다.

| 결정 | 문제 공간 | Cyber의 답 |
|---|---|---|
| 값이 어디에 사는가 | stack VM(피연산자 스택), accumulator VM(암시 레지스터 하나), register VM(명령이 슬롯을 이름) | register VM. 슬롯은 태그 없는 8바이트이고, 값 하나가 슬롯 여러 개를 차지할 수 있다(`str` 3, `?int` 2) |
| 슬롯을 어떻게 고르는가 | graph coloring, linear scan, 혹은 할당 "문제"를 풀지 않는 스택식 배정 | 0.5.10까지는 스택식 배정(`reg_end` 정수 하나). 0.5.12부터 MIR 위에서 저장소 수명 구간의 linear scan으로 배정하고, 복사로 이어진 지역 변수는 간섭이 없으면 같은 슬롯에 합친다(4.3절). 레지스터가 모자랄 일이 없어 spill은 없다 |
| 호출이 무엇을 복사하는가 | 인자 복사 + 새 프레임, 혹은 프레임 겹침 | 겹침. 인자 · 반환값을 복사하지 않고, 대가로 스택이 연속 배열이어야 하며 커질 때 스택 안 포인터를 고쳐야 한다(4.5절, 4.10절) |
| 호출 비용을 어떻게 줄이는가 | JIT, superinstruction, inline, quickening | 낮추기 단계의 inline과 손으로 고른 몇 개의 융합 명령(`add_i16`, `add_mul_i16`, `and_64`). JIT과 C 백엔드는 지웠다(4.12절) |
| 예외적 경로를 어떻게 다루는가 | 정상 경로에 검사 명령, 혹은 표 기반(zero-cost) | 표 기반. 디버그 심볼 표, 포인터 레이아웃 표, cancel 표, 인라인 구간 표를 pc로 찾는다. 정상 경로에 추가되는 명령은 overflow 검사와 경계 검사 같은 "의미상 필요한" 것뿐이다 |

여기에 0.5.12가 여섯째 결정을 더했다. 트리 IR과 명령 배열 사이에 층을 하나 더 둘 것인가. Cyber의 답은 "둔다, 다만 SSA가
아니라 place 기반의 CFG로"이다. 동기는 코드 생성이 아니라 검사 쪽에 있었다. move, 초기화, borrow의 lifetime 같은 흐름
민감 분석은 sema가 한 번 전진하며 훑는 동안 손으로 하고 있었다. 이것을 CFG 위의 데이터 흐름으로 옮기려면 CFG가 먼저
있어야 한다(`project_mid_ir.md` "근거"). 0.5.13 시점에 옮겨 온 것은 코드 생성과 그 최적화(인라인, 레지스터 필드, 복사
제거)까지이고, 검사는 아직 sema에 있다(8절 10).

다른 언어 구현이 고른 자리는 이렇다.

- CPython은 stack VM이다. 3.11부터는 명령을 실행 중에 특수화된 변종으로 바꿔 쓰는 specializing adaptive interpreter(PEP
  659)를 둔다.
- V8 Ignition은 accumulator 하나와 레지스터 파일을 함께 쓴다.
- Lua 5와 Dalvik은 register VM이다.
- WebAssembly와 JVM은 stack 기반이되, 검증기(validator / verifier)가 타입이 맞는 스택 높이를 정적으로 보장한다.

Cyber는 정적 타입 register VM이면서 검증기가 없고, 컴파일러 출력을 신뢰한다.

## 3. 이론적 배경과 계보

### 3.1 stack VM과 register VM

stack-based VM의 추상 기계로서의 원형은 Landin의 SECD 기계("The Mechanical Evaluation of Expressions", 1964)다.
바이트코드 형식으로는 Pascal P-code와 Smalltalk-80을 거쳐 JVM과 CPython으로 이어진다. 피연산자를 암시 스택에서 꺼내
쓰므로 명령이 짧고, 컴파일러가 피연산자 위치를 따질 필요가 없다.

register-based VM의 대표는 Lua 5.0이다(Ierusalimschy · de Figueiredo · Celes, "The Implementation of Lua 5.0", J.UCS
11(7), 2005). 지역 변수를 activation record 안의 "레지스터"에 고정하고, 명령이 레지스터 번호를 직접 적는다. 같은 논문은
대가도 적는다. 명령이 피연산자를 이름해야 하므로 커지고(Lua 5.0은 4바이트 고정) decoding 비용이 붙는다.

두 방식을 정량으로 비교한 연구는 Shi 외의 "Virtual Machine Showdown: Stack Versus Registers"다(학회판 VEE 2005는 Shi ·
Gregg · Beatty · Ertl, 확장판 ACM TACO 4(4), 2008은 Shi · Casey · Ertl · Gregg). TACO판은 JVM 바이트코드를
레지스터형으로 번역했다. 실행 명령 수는 평균 46% 줄고 바이트코드 크기는 26% 늘었다. AMD64에서 속도는 switch dispatch로
평균 1.48배, inline-threaded dispatch로 1.15배 빨라졌다. dispatch가 쌀수록 레지스터형의 이득이 줄어든다는 것이 이 결과의
두 번째 절반이다.

Cyber는 레지스터 쪽을 골랐다(dispatch는 computed goto, 05장). 정적 타입이라 피연산자 형이 명령에 이미 박힌다는 점이 그
선택과 맞물린다(`add`, `fadd`, `fadd32`, `cmp_str`). 명령 하나가 하는 일이 작아 dispatch 비중이 크기 때문이다.

V8 Ignition(2016)은 그 중간이다. 스스로를 register machine이라 부르지만, accumulator register가 많은 명령의 암시 입력과
출력이어서 그만큼 피연산자 필드가 줄어든다.

Dalvik은 겉모습이 Cyber와 가장 닮았다. 명령 단위가 16비트 code unit이고 레지스터 필드 폭이 명령 형식마다 다르다(4 · 8 ·
16비트). Cyber는 레지스터 피연산자가 언제나 16비트 한 유닛이라, 레지스터 폭에 따라 형식이 갈라지는 일(`move` /
`move/from16` / `move/16` 같은)이 없다. 즉치와 주소만 2 ~ 4유닛을 쓴다(4.7절).

### 3.2 값이 슬롯 여러 개를 차지하는 VM

동적 언어 VM에서 슬롯 하나는 tagged value 하나다. Lua 5.0의 `TObject`와 5.1부터의 `TValue`는 tagged union이고 64비트
플랫폼에서 16바이트다. 0.3의 Cyber는 NaN-boxing 8바이트였다. 정적 타입 VM은 값의 크기를 컴파일 때 알므로 슬롯 여러 개를
연속으로 쓸 수 있다. JVM의 category 2 값(`long` · `double`이 지역 변수 슬롯 둘)이 먼 선례다.

Cyber는 이것을 일반화했다. 값이 차지하는 슬롯 수는 `type_reg_size(t) = (size + 7) >> 3`(`src/bc_emit.zig:988`)이다.
`str`은 3슬롯, `?int`는 태그와 페이로드로 2슬롯, 필드 두 개짜리 struct는 2슬롯이다. 다중 슬롯 값을 옮기는 명령(`mov_2` ~
`mov_4`, `mov_n`, `load_2w` ~ `load_4w`, `store_*w`)이 따로 있다.

### 3.3 레지스터 할당: 풀지 않던 쪽에서 가볍게 푸는 쪽으로

register allocation의 고전은 Chaitin의 graph coloring(SIGPLAN Symposium on Compiler Construction, 1982)과 Poletto ·
Sarkar의 linear scan(ACM TOPLAS 21(5), 1999)이다. 둘 다 물리 레지스터 수가 고정된 네이티브 코드용이고, live range를
계산해 간섭을 피한다.

인터프리터는 레지스터가 사실상 무한하므로(Cyber는 `Reg = u16`, `src/bc_emit.zig:19`) spill을 정하는 할당 "문제"가 없다.
Lua 5와 0.5.10까지의 Cyber는 지역 변수마다 선언 순서로 고정 슬롯을 주고, 식의 임시는 스택처럼 쌓았다 내렸다. liveness
분석도 coloring도 없었다. 그 대가가 인라인 뒤의 `mov` 사슬과 블록 끝까지 묶이는 슬롯이었다.

0.5.12의 MIR 경로는 두 고전에서 조각을 하나씩 가져왔다.

- 배정은 linear scan의 뼈대다. 지역 변수마다 배치 순서 위의 구간 하나를 만든다. 저장소가 살아 있을 수 있는 첫 지점부터
  마지막 지점까지다. 그 구간을 시작 순서로 훑으며, 겹치는 구간이 쥐지 않은 가장 낮은 슬롯을 준다.
- 복사 제거는 Chaitin의 간섭 정의를 쓴다. 복사 `d = s`로 이어진 두 지역 변수는, 한쪽에 값을 쓰는 지점에 다른 쪽의 값이
  살아 있지 않으면 같은 슬롯을 쓴다. 그 쓰기가 바로 그 복사인 경우는 예외다.

물리 레지스터 수라는 제약이 없으니 coloring과 spill은 필요 없고, 목적은 프레임 크기와 `mov` 수를 줄이는 것뿐이다(4.3절).
SSA는 쓰지 않는다. 지역 변수 256개라는 한계는 트리 IR 쪽에 그대로 있다(6.11절).

### 3.4 호출 규약과 프레임 겹침

calling convention에서 인자 복사를 없애는 방법이 frame overlap이다. Lua 5.x 구현의 `OP_CALL A B C`는 `R(A)`에 함수,
`R(A+1)..`에 인자를 두고 피호출자의 프레임 바닥을 인자 위치로 잡는다. 이것은 고정 인자 함수의 경우이고, 5.1 이후의
vararg 함수는 고정 매개변수를 가변 인자 위로 옮겨 복사한다. Lua 5.0 논문은 이 방법을 "a kind of register window"라
부른다. 인자를 첫 빈 레지스터부터 연속으로 평가하고, 호출 때 그 레지스터들이 피호출자 activation record의 일부가 된다.
이름의 출처는 Berkeley RISC에서 SPARC로 이어진 register window다. 호출자의 out 레지스터가 피호출자의 in 레지스터가 되는
하드웨어 겹침이다.

Lua에서 반환은 겹치지 않는다. `OP_RETURN`이 결과를 `R(A)..`로 내려 복사한다. Cyber는 같은 구조에 "반환 슬롯도 겹친다"를
더했다. 피호출자의 `%0`이 호출자가 예약한 반환 임시 그 자체다(4.5절).

겹침은 스택이 하나의 연속 배열이어야 성립하고, 연속 배열은 커질 때 옮겨진다. Go는 1.3(2014)에서 segmented stack을
contiguous stack으로 바꾸며, 컴파일러가 남긴 stack map으로 스택 안 포인터를 고치게 했다. Cyber는 같은 일을 호출 지점마다
기록한 pointer layout으로 한다(4.10절). Rust는 스택을 옮기지 않으므로 이 문제가 없다.

### 3.5 inline과 superinstruction

명령 하나의 일이 작은 인터프리터에서는 dispatch가 실행 시간의 큰 몫을 차지한다. 정확히는 dispatch의 indirect branch와 그
misprediction이다(Ertl · Gregg, "The Structure and Performance of Efficient Interpreters", JILP 5, 2003). 그래서 실행
명령 수를 줄이는 기법이 곧 인터프리터 최적화다.

자주 이어지는 명령을 하나로 합치는 기법은 Proebsting("Optimizing an ANSI C Interpreter with Superoperators", POPL
1995)이 superoperator라는 이름으로 내놓았다. superinstruction은 같은 것을 가리키는 Forth · Ertl 계열 문헌의 용어다. 두
계열 모두 프로파일이나 식 트리 빈도에서 합칠 조합을 자동으로 고른다. Cyber에는 손으로 고른 소수의 superinstruction만
있고 자동 선택은 없다. `add_i16`(상수 로드 + 덧셈), `add_mul_i16`(포인터 인덱싱 `a + i*k`), `and_64`(마스크 상수 로드 +
and)가 그것이다. 앞의 둘은 즉치 피연산자 변종이라고 불러도 된다.

PEP 659식 quickening(실행 중 명령을 특수화 변종으로 덮어쓰기)도 없다. 타입이 정적이라 특수화할 동적 타입 정보가 없다.

호출 자체를 없애는 inline은 트리 IR을 MIR로 낮추는 단계에서 한다. 0.5.10까지는 바이트코드 생성기가 했다. Cyber는
inline으로 사라진 프레임을 스택 트레이스에서 되살리기 위해 인라인 구간 표를 둔다. 최적화 컴파일러가 deoptimization과
디버깅을 위해 인라인 프레임 정보를 남기는 것과 같은 발상이다.

### 3.6 표 기반 정리 경로

"zero-cost" 예외 처리는 정상 경로에 명령을 넣지 않고, 컴파일러가 만든 표를 예외가 날 때만 읽는다. de Dinechin("C++
Exception Handling for IA-64", USENIX WIESS 2000)이 setjmp/longjmp 기반 방식과 table-driven 방식의 비용을 비교하며
IA-64용 구현을 기술했고, unwind 중 정리 코드가 놓이는 자리를 landing pad라 불렀다. 같은 설계가 Itanium C++ ABI의
exception handling 절(unwind 표, 언어별 personality routine, landing pad)로 명문화되어 지금의 GCC와 Clang이 쓴다.

Cyber의 `cancel_table`(지점 pc → 패드 pc)은 같은 구조를 fiber 취소에 쓴다. 차이는 셋이다. 예외 객체가 없고, personality
routine이 없으며, 사용자 코드가 가로챌 수 없다(소멸자만 돈다). Cyber의 panic은 이 표를 쓰지 않는다. panic은 프레임을
기록만 하고 지역 변수를 해제하지 않는다(`docs/decisions/project_bc_inline.md` 2단계).

### 3.7 이 장에 씌우지 말 것

- SSA가 아니다. MIR은 place 기반이고 phi가 없다. 레지스터 배정은 linear scan의 뼈대와 간섭 기반 합치기를 쓰지만
  coloring과 spill은 없다(레지스터가 모자라지 않는다). "최적화 컴파일러"라 부를 만한 것도 아니다. MIR 패스는 주소 전달
  하나이고, 상수 접기는 sema가, 인라인은 낮추기가 한다.
- "verifier가 있는 바이트코드"가 아니다. `cl_vm_validate`(`docs/decisions/project_vm_validate.md`)는 세션을 리셋하지
  않는 컴파일 검사 API이지 바이트코드 검증기가 아니다. `src/bytecode.zig`에 `RecordOpcodes`와 `checkBytecode`가
  언급되지만, `builtin.mode == .debug and false`로 꺼진 디버그 장치다(코드 판독). `mir.verify`(`src/mir.zig:1118`)도
  바이트코드 검증기가 아니다. 낮춘 MIR 본문의 모양(끝나지 않은 블록, 저장소가 죽은 지역 변수의 사용 등)을 Trace
  빌드에서만 확인하는 컴파일러 내부 검사다.
- "copy-and-patch JIT가 있다"고 쓰지 않는다. upstream의 `src/jit/` 스텐실은 동작하지 않는 채로 물려받아 0.4.3에서
  지웠다(`b4145397`). 그 스텐실은 Xu · Kjolstad, "Copy-and-Patch Compilation", OOPSLA 2021 방식으로 보이나 의도는
  추정이다.

### 3.8 중간 IR 한 층

AST에서 나온 타입 붙은 트리와 기계 수준 코드 사이에 CFG 꼴의 IR을 하나 더 두는 설계는 Rust의 MIR(RFC 1211, 2015 제안,
2016에 기본 경로)과 Swift의 SIL이 대표다. Rust는 borrow checking을 MIR 위로 옮기고서야 non-lexical lifetimes(RFC 2094,
2018 edition)를 구현했다. Swift는 SIL의 ownership SSA(OSSA)에서 ARC 최적화와 ownership 검증을 한다. Cyber의 결정
문서(`docs/decisions/project_mid_ir.md`)는 이 둘을 선례로 든다. MLIR(여러 추상 수준의 dialect를 한 틀에 담는 컴파일러
인프라)은 동기가 다르다는 이유로 기각했다.

Cyber의 MIR이 Rust MIR에서 가져온 것은 꼴이다. 기본 블록과 terminator, 중첩 식이 없는 문장, place(지역 변수 + 필드 ·
원소 · deref 경로), `copy` · `move` 피연산자, `storage_live` · `storage_dead`가 그렇다. SSA가 아닌 것도 Rust MIR과 같다.
가져오지 않은 것은 타입 검사기의 region 추론과, 0.5.13 시점에는 MIR 위의 검사 자체다. 이름이 같은 V. Makarov의 MIR
프로젝트(경량 JIT용 IR)와는 관계가 없다.

이 절의 서지는 결정 문서의 인용을 옮긴 것이고, 이번 판에서 원문 대조 절차를 다시 거치지 않았다.

## 4. Cyber의 메커니즘

### 4.1 파이프라인에서의 위치: 드라이버, MIR, 낮추기

```
sema (03장)            codegen.zig        mir_lower.zig       mir_opt.zig      mir_bc.zig                  vm.c (05장)
Chunk.ir.func_blocks ─▶ genAll ─▶ 함수마다: lowerFuncBlock ─▶ forwardAddrs ─▶ Gen.genBody ───────────────▶ ByteCodeBuffer.ops (u16[])
(트리 IR)                 │        (트리 IR → mir.Body,        (p = &x의       ├ assignRegs (+ mir_coalesce)   + 부가 표
                          │         인라인 포함)                p.*.f → x.f)   └ 블록 배치 순서로 genStmt · genTerm
                          │                                                       └ bc_emit.zig (명령 인코딩, 프레임, 포인터 레이아웃)
                          ├─ emit.prepareAll: intrinsic 표시, 전역 슬롯, 함수 id, vtable 예약
                          └─ emit.finishAll: 재배치(call / 전역 주소), vtable 채우기, rt_ready
```

`codegen.genAll`(`src/codegen.zig:15`)이 유일한 진입점이고 `compiler.zig:1202`가 부른다. 78줄짜리 드라이버라서 하는 일은
순서를 정하는 것뿐이다.

| 단계 | 위치 | 하는 일 |
|---|---|---|
| 타입 점검 | `bc_emit.prepareAll` `src/bc_emit.zig:25-68` | 새 타입의 kind를 훑어 `bare`면 `error.Unexpected` |
| intrinsic 등록 | `:70-78` | `str`의 소멸자 · `==` · 복사 함수에 `gen_intrinsic`을 표시한다. 호출 대신 `dtor_str` · `cmp_str` · `copy_str` 한 명령이 된다(`mir_lower.lowerIntrinsic` `src/mir_lower.zig:1754`가 `Stmt.intrinsic`으로 낮춘다). 사용자가 `@copy`를 정의하면 `copy_str`을 쓰지 않는다 |
| 청크 준비 | `:80-99` | 명령 버퍼 2048유닛 선할당, `prepareSym` · `prepareFunc`. 실패한 컴파일이 남긴 함수(`carry_funcs`)는 main 청크와 함께 생성 |
| vtable 예약 | `:101-108` | trait 구현마다 vtable 배열 |
| 본문 생성 | `codegen.genChunkInner` `src/codegen.zig:42` | 청크의 `func_blocks`를 순서대로 `mir_bc.genFuncBlock`(`src/mir_bc.zig:32`) 또는 `genMainBlock`(`:96`)에 넘긴다. 컴파일 타임에만 평가되는 함수(`stmt.skip`)는 건너뛴다 |
| 청크 마무리 | `bc_emit.finishChunk` `:114` | 버퍼를 `shrinkAndFree`로 줄이고(세션이 eval마다 청크를 남긴다) 함수의 절대 pc를 확정한다. 버퍼 재할당이 끝난 뒤에야 `ops.items.ptr + pc`가 안정되기 때문이다 |
| 재배치 · 마무리 | `bc_emit.finishAll` `:150` | `call`의 u48 대상과 전역 변수의 주소를 `static_pc`로 덮어쓰고, vtable을 채우고, 새 청크를 `rt_ready`로 바꾼다(검증 API가 처음 로드한 모듈의 초기화와 연결, `project_vm_validate.md`) |

함수 하나의 생성은 네 걸음이다(`mir_bc.genFuncBlock`).

1. `mir_lower.lowerFuncBlock`이 트리 IR의 함수 블록을 `mir.Body`로 낮춘다. 본문과 작업 목록은 `Compiler.mir_cache`에
   두고 다음 함수가 다시 쓴다(`Body.reset`). 함수마다 할당하고 해제하는 비용이 낮추기 자체만큼 들었기
   때문이다(`mir_bc.Cache` 주석).
2. `body.buildSuccs()`가 terminator에서 후속 블록 목록을 만들고, `mir_opt.forwardAddrs`가 주소 전달을 한다(4.3절).
3. Trace 빌드면 `mir.verify`로 본문을 검사하고, 환경 변수 `CYBER_MIR_DUMP=<함수 이름>`(main 블록은 `main`)이 맞으면
   MIR을 표준 오류로 찍는다(`dumpBody`, `src/mir_bc.zig:193`).
4. `emit.beginFunc` → `Gen.genBody` → `emit.endFunc`로 바이트코드를 낸다. 프레임이 65535슬롯을 넘으면 그 함수의 출력을
   되돌리고(`Snapshot`, `:134`) 다른 배정 정책으로 다시 낸다(4.3절).

0.5.10부터 이 단계의 입력이 줄었다. core와 표준 모듈은 `Chunk.lazy_bodies`로 표시된다. 이런 모듈의 함수는 IR이 처음
가리킬 때나 trait 구현일 때만 sema와 생성 대상이 된다(`docs/decisions/project_startup_compile_cost.md` "한 것").

실행 확인: `print(1)` 한 줄 프로그램의 `cyber compile` 덤프에는 함수 137개 · 명령 1,777줄이 나온다. `use os`를 더하면
함수 205개 · 명령 2,917줄이다(`nop32` 헤더 줄 제외). 0.5.10은 111개 · 1,660줄과 168개 · 2,793줄이었다. 늘어난 몫은 전역
변수를 소멸시키는 `@program_deinit` · `core.@deinit` 같은 새 런타임 지원 함수와 core의 변화이고, MIR과는 무관하다.

#### MIR의 꼴

`src/mir.zig`가 기준이다. 본문 하나(`Body`, `:427`)는 함수, generator, 람다, main 블록 가운데 하나이고 arena 하나에
산다.

```
Body      locals: [Local]    0 = 반환값, 1.. = 매개변수, 람다는 그 뒤에 closure, 나머지는 user · temp
          blocks: [Block]    entry = 0
          inline_sites: [InlineSite{func, node, parent}]
Block     stmts: [Stmt]  marks: [Mark{at, local, live}]  term: Terminator
Place     = Local + [Proj]            Proj: field(offset, type) | index(Local) | deref | variant(case, type) | captured(idx, type)
Operand   = copy Place | move Place | constant(type, bits)
Rvalue    = use | binop | offset(base + index * scale) | unop | compare | cast | borrow(& · && · raw, Place)
          | aggregate(init · init_case · init_zero, box?) | closure | string | func_ptr | func_union
          | global_addr | lift | trait_obj | undef | unwrap_addr
Stmt      = assign(Place, Rvalue) | retain(Place) | intrinsic(dest?, dtor_str · cmp_str · copy_str, args) | nop | breakpoint
Terminator= goto | switch_(discr, cases, otherwise) | return_ | return_gen | yield_end | cancel_return
          | call(dest?, callee, args, next, cancel) | drop(place, deinit, next, cancel)
          | suspend_(yield · await_ · suspend_, value?, resume_, cancel, deinit?) | unreachable_ | panic
Callee    = func | ptr | func_union | extern_ptr | trait(recv, vtable_idx) | gen_next | gen_end | fiber_resume
Cancel    = none | keep | pad(Block)
```

읽는 요령은 넷이다.

- SSA가 아니다. 지역 변수 하나에 값을 여러 번 쓸 수 있고 phi가 없다. 자리(place)가 바이트코드 프레임의 슬롯과 거의 1:1로
  대응한다(`mir.zig` 머리 주석).
- 중첩 식이 없다. `a * b + c - 3`은 임시 둘을 거치는 문장 셋이 된다(아래 덤프). 평가 순서는 낮추기가 임시로 고정한다.
- lifetime 표시는 문장 목록 밖에 따로 둔다(`Block.marks`). `storage_live` · `storage_dead`가 본문의 대부분이라, 문장만
  보는 패스가 표시를 건너뛰는 비용이 컸다(`Block` 주석). 출력기는 예전처럼 문장 사이에 섞어 찍는다.
- 프레임 아래에서 스크립트 코드가 돌 수 있는 일은 모두 terminator다. 호출만이 아니라 `drop`(참조 계수가 0이 되면
  소멸자를 부른다)과 `suspend_`도 그렇다. 그런 지점마다 `cancel` 간선이 붙을 수 있고, 그것이 4.9절의 cancel pad다. 정리
  코드가 블록으로 보이므로 "지점마다의 패드"가 CFG의 간선이 됐다.

모든 `Stmt`와 `Terminator`에는 소스 노드와 인라인 site 번호가 있다. site 번호는 `no_inline`이 아니면
`Body.inline_sites`의 색인이다. 진단 위치, 디버그 심볼, `inline_sites`가 여기서 나온다.

6.1절의 `calc`, 6.2절의 `tri`, 6.5절의 `heap`은 이렇게 낮아진다(실행 확인: `CYBER_MIR_DUMP=calc`, Trace 빌드).

```
fn calc (func)                         fn tri (func)                              fn heap (func)
  _0: Int ret                            _0: Int ret                                _0: Int ret
  _1: Int param a                        _1: Int param n                            _1: Int param n
  _2: Int param b                        _2: Int user s                             _2: Ref user p
  _3: Int param c                        _3: Int user i                           bb0:
  _4: Int temp                           _4: bool temp                              storage_live _2
  _5: Int temp                         bb0:                                         _2 = box init Res {copy _1}
bb0:                                     storage_live _2                            _0 = imul copy _2.*.@0, const 2: Int
  storage_live _4                        _2 = const 0: Int                          drop _2 with @deinitObject -> bb2 cancel bb1
  storage_live _5                        storage_live _3                          bb1:
  _5 = imul copy _1, copy _2             _3 = const 0: Int                          cancel_return
  _4 = add move _5, copy _3              goto bb1                                 bb2:
  _0 = sub move _4, const 3: Int       bb1:                                         return
  storage_dead _5                        storage_live _4
  storage_dead _4                        _4 = cmp.lt copy _3, copy _1
  return                                 switch move _4 [1 => bb2] else bb3
                                       bb2:
                                         storage_dead _4
                                         _2 = add copy _2, copy _3
                                         _3 = add copy _3, const 1: Int
                                         goto bb1
                                       bb3:
                                         storage_dead _4
                                         goto bb4
                                       bb4: goto bb5
                                       bb5: _0 = copy _2
                                            return
```

`nop declare: …` 같은 Trace 전용 라벨 문장은 지웠다. `add` · `sub` · `imul`은 부호 있는 정수 타입이면 overflow 검사
명령이 되고 아니면 감긴다. MIR의 연산 이름은 그 구분을 타입에 맡긴다(`BinOp` 주석, `:120`). 빈 `goto` 블록(`bb3` → `bb4`
→ `bb5`)은 MIR을 고쳐 쓰는 정리 패스가 없어 남는다. 하지만 배치에서 다음 블록으로 가는 `goto`는 명령을 내지 않으므로
바이트코드에는 흔적이 없다.

#### 낮추기

`Lowerer`(`src/mir_lower.zig:168`)는 트리 IR을 한 번 걸으며 블록을 쌓는다.

| 트리 IR | MIR |
|---|---|
| `if_block` · `switch_stmt` · `and_op` · `or_op` | `switch_` terminator와 블록(`lowerIf` `:507`, `lowerSwitch` `:546`) |
| `loop_block` · `forRangeStmt` · `break_` · `continue_` | CFG 간선. 루프 머리로 가는 간선이 back edge(`lowerLoop` `:608`, `lowerForRange` `:641`) |
| `block` 끝 · `pop_locals` | 떠나는 지역 변수의 `storage_dead` |
| `declare_local` · `set_local` · `set_field` · `set_deref` · `set_global` · `setCaptured` | `assign`(place). 전역 변수는 `global_addr`로 주소를 얻어 `deref`로 읽고 쓴다 |
| `release` | `drop` terminator. `retain` 식은 값 뒤의 `retain` 문장 |
| `ret` · `set_ret` | `_0`에 `assign` 뒤 `return_` |
| `yield` · `await_` · `suspend_` · `gen_next` · `fiber_resume` | `suspend_` · `call` terminator |
| `call*` | `call` terminator, 또는 인라인(4.11절) |

트리 IR의 지역 변수 id는 블록이 끝나면 되돌려 쓰는 슬롯 번호다. 그래서 낮추기는 id를 스택(`ir_locals`)으로 MIR 지역
변수에 대응시키고, `declare_local`마다 새 MIR 지역 변수를 만든다. 식 중간의 값은 `temp` 지역 변수가 되고, 문장이 끝나면
그 저장소도 끝난다. `return` · `break` · `continue` · `trap` 뒤의 문장은 실행될 수 없으니 낮추지 않는다(`cur == null`).

평가 순서(`project_eval_order.md`)는 여기서 고정된다. 호출 인자와 `init`의 피연산자는 왼쪽부터 평가한다. 뒤쪽에 코드를
돌릴 수 있는 피연산자가 있으면 그 앞의 자리 읽기를 임시에 복사해 둔다(`lowerArgs`, `:1915`). 그래서
`two(x, set(&&x, 7))`은 옛 `x`를 넘긴다. 그 임시는 프레임 공간을 따로 쓰지 않는다. 호출로 `move`되어 끝나고, 배정이 인자
슬롯 그 자체를 준다(4.5절).

이 규칙을 어기는 결함 둘이 등록부에 열려 있다. 원소 읽기 인자 `q[one(1)]`(N-69)와 `void` 호출 인자(N-81)는 뒤 인자보다
늦게 평가된다(기록 인용: 등록부의 2026-12-22 재실행. 이 장에서 다시 돌리지 않았다).

낮추기가 받지 않는 꼴은 `error.MirUnsupported`다. 0.5.12에서는 그런 함수만 옛 트리 경로로 물러났다. 0.5.13에는 물러날
곳이 없어 'Internal error: the code generator does not cover …' 컴파일 오류가 된다(`reportUnsupported`, `:93`). sema가
막는다고 본 분기이므로 닿으면 컴파일러 결함이다.

`mir_lower.zig`의 머리 주석은 아직 "Covered now: … scalars … structs that need no cleanup"이라는 1단계 시절의 범위를
적고 있다. 지금은 모든 함수가 이 경로다(코드 판독: `codegen.zig`에 다른 분기가 없다).

#### 예제로 보기: 인자 자리의 옛 값을 지키는 `mov`

`lowerArgs`의 규칙은 "뒤에 코드를 돌리는 인자가 있으면 앞의 자리 읽기를 임시에 복사한다"이다. 이 규칙을 명령 하나로
확인한다. 같은 두 인자를 순서만 바꿔 부른다.

```cy
-- x04_evalarg.cy
fn set(p &&int, v int) -> int:
    p.* = v
    return v

fn two(a int, b int) -> int:
    return a * 100 + b

x := 1
print(two(x, set(&&x, 7)))
print(two(set(&&x, 3), x))
```

```
107
303
exit=0
```

두 호출은 `set`과 `two` 모두 main에 인라인된다. main 부분의 덤프 발췌다(`print`의 명령은 뺐다).

```
0:88 .const_16s: %1 = 1                       # x
0:91 .mov: %3 = %1                            # two(x, set(..)): 옛 x를 a의 자리에 복사
0:94 .const_16s: %1 = 7                       # set의 p.* = v. 주소 전달이 p.*를 x로 바꿨다
0:97 .const_16s: %5 = 100
0:100 .mul_ovf: %4 = %3 * %5 i64              # a * 100은 복사본 %3을 읽는다
0:105 .add_ovf: %2 = %4 + %1 i64              # b는 7. x와 합쳐져 %1을 그대로 읽는다
...
0:138 .const_16s: %1 = 3                      # two(set(..), x): set이 먼저 x를 3으로
0:141 .mov: %3 = %1                           # set의 결과(a)
0:144 .const_16s: %5 = 100
0:147 .mul_ovf: %4 = %3 * %5 i64
0:152 .add_ovf: %2 = %4 + %1 i64              # x는 마지막 인자라 복사 없이 읽힌다
```

- 첫 호출의 `mov %3 = %1`이 규칙의 비용 전부다. 이것이 없으면 `a`와 `b`가 모두 `%1`을 읽어 `707`이 된다. 합치기도 이
  `mov`를 지우지 못한다. `%1`이 다시 쓰이는 지점에 `a`의 값이 살아 있어 둘이 간섭하기 때문이다(4.3절).
- 둘째 호출의 마지막 인자 `x`에는 보호할 이유가 없다. `lowerArgs`는 마지막 "단순하지 않은" 인자(`last_complex`)보다 앞의
  자리 읽기만 복사한다.
- C는 인자의 평가 순서를 정하지 않는다. 같은 모양의 프로그램(`two(x, set(&x, 7))`, `two(set(&x, 3), x)`)을 x86_64에서
  돌리면 clang은 `107` · `303`이고, gcc 13.3은 오른쪽부터 평가해 `707` · `307`이다. 순서를 정한 언어는 이 `mov`를 의무로
  지고, 정하지 않은 언어는 결과를 컴파일러에 맡긴다. 전역 변수 `x`로 옮겨 쓴 Python 3도 `107` · `303`이다.

### 4.2 함수와 main이 버퍼에 놓이는 모양

```zig
// src/bc_emit.zig:1091-1145 (beginFunc · endFunc 발췌)
const header_pc = c.buf.ops.items.len;
try c.buf.pushOpSlice(.nop32, &.{0, 0});            // 함수 id를 담는 헤더
...
const chk_stk_pc = c.buf.ops.items.len;
try c.buf.func_table.append(c.alloc, chk_stk_pc);
try c.pushFCode(.chk_stk, &.{ 0, 0 }, node);        // 반환 슬롯 수, 프레임 크기: 나중에 채운다
try push_site_ptr_layout(c, chk_stk_pc);            // 매개변수의 포인터 레이아웃
// ... mir_bc.Gen.genBody: 본문 블록들(generator의 deinit 코드 포함), 그 뒤에 side code(cancel pad) ...
c.buf.ops.items[start.chk_stk_pc + 1].val = c.cur_proc.ret_size;
c.buf.ops.items[start.chk_stk_pc + 2].val = c.getMaxUsedRegisters();
if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {            // 제너레이터 힙 프레임 크기도 같은 값으로
    c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
}
```

- `nop32` 헤더는 함수 진입 바로 앞에 놓여 함수 id를 담는다. 덤프와 디버그 정보가 이것으로 함수를 찾는다.
- `chk_stk`의 프레임 크기는 본문을 다 낸 뒤의 `max_regs`다. 자리만 잡아 두고 나중에 채운다. 배정이 끝나도 scratch
  레지스터와 호출 프레임이 그 위로 얼마나 올라갈지는 명령을 내 봐야 알기 때문이다.
- 블록의 순서는 `mir.layout`(`src/mir.zig:659`)이 정한다. 정상 간선 위의 reverse postorder이고, 블록의 첫 후속은
  가능하면 그 블록 바로 뒤에 온다. 그래서 `if`는 본문으로 떨어지고(fall through) 루프의 back edge가 뒤로 가는 `jump`
  하나가 된다.
- cancel pad는 "side code"로 본문 뒤에, 그 지점이 나온 순서로 놓인다. 그래서 함수의 "끝"은 마지막 `ret`이 아니라 마지막
  패드이고, `cancel_table`은 pc 순으로 정렬된 채 채워진다(4.9절).
- generator의 deinit 코드는 side code가 아니라 정상 후속이다(`Terminator.numNormal`, `src/mir.zig:347`). VM이 `ret_gen`
  · `ret_y` 바로 다음 명령에서 그것을 찾으므로, 첫 후속으로 두어 지점 바로 뒤에 놓이게 한다(`genResume`,
  `src/mir_bc.zig:2140`).

main은 다르다(`genMainBlock`, `src/mir_bc.zig:96`). 헤더도 `chk_stk`도 패드도 없다.
`reserveMainRegs`(`src/bc_emit.zig:1002`)가 슬롯 `%0` 하나를 예약하므로 지역 변수는 `%1`부터다. `return_`은 `ret` 대신
`end`가 된다.

`mainStackSize`는 `popProc` 앞에서 읽는다. 0.4.2 시절에는 뒤에서 읽었다. 그래서 safe 빌드가 pop한 자리에 채운
`0xAAAA`(43690슬롯)를 main 스택 크기로 썼다. 0.4.3(`07e66fad`, 2026-11-04)에서 고쳤다.

### 4.3 레지스터 배정: 저장소 수명의 linear scan과 합치기

함수 프레임의 슬롯 지도에서 호출 규약이 정하는 앞부분은 그대로다(`reserveFuncSlots`, `src/bc_emit.zig:687`).

```
[ret 0..r-1] [callinfo] [ret_pc] [ret_fp] [callee] [params...] [locals...] [scratch · 호출 프레임]
 %0           %r         %r+1     %r+2     %r+3     %r+4 ..     base ..     liveTop ..
```

반환값(`_0`)은 `%0`, 매개변수는 호출 규약이 준 자리, 람다의 closure는 callee 슬롯에 놓인다. `Proc.reg_end`는 이제
"매개변수 다음 슬롯"(`base`)에 머문다. 0.5.10까지는 이 정수를 올리고 내리는 것이 배정의 전부였다. 지금은 그 위의 모든
지역 변수를 `Gen.assignRegs`(`src/mir_bc.zig:650`)가 한 번에 정한다.

1. 저장소의 may-live 집합. `storage_live` · `storage_dead` 위의 전진 합집합 데이터 흐름으로 블록 시작마다 "저장소가 살아
   있을 수 있는 지역 변수"의 집합(`ins`)을 구한다. 블록은 배치 순서(본문의 reverse postorder, 그 뒤에 side code)로 돈다.
   그래서 back edge를 따라 변화가 있을 때만 한 바퀴를 더 돈다. 낮추기가 루프 본문의 지역 변수를 back edge 앞에서
   끝내므로 그런 일은 드물다(주석 `:697-701`).
2. live range. 배치 순서 위의 점(블록 시작, 문장, 블록 끝)마다 번호를 매기고, 지역 변수마다 살아 있을 수 있는 첫 점과
   마지막 점을 구간 하나로 잡는다(`LiveRange`, `:301`). 구간 안에 빈틈이 있어도 하나로 본다. 어느 점에서도 살아 있지
   않은 지역 변수는 구간이 없고 아무와나 슬롯을 나눈다.
3. 합치기. `mir_coalesce.coalesce`(`src/mir_coalesce.zig:512`)가 복사로 이어진 지역 변수를 그룹으로 묶는다. 그룹은
   대표(lead)의 슬롯을 함께 쓴다. 대표는 매개변수가 있으면 그 매개변수이고, 없으면 구간이 먼저 시작하는 구성원이다.
   대표의 구간은 구성원 구간들의 hull이 된다.
4. linear scan. 구간을 시작 순서로 훑으며, 아직 끝나지 않은 구간이 쥐지 않은 가장 낮은 슬롯을 준다(`:895-898`의 주석:
   "Two locals share registers only when their ranges do not meet … or when they are in one group"). 점을 순서대로
   방문하며 구간을 만들었으므로 정렬이 필요 없다.
5. 호출 슬롯 배치(`wantFrameSlots`, `:1065`). 호출의 목적지와 인자가 될 대표에게는 그 호출 프레임의 슬롯 자체를 주려고
   시도한다(4.5절).

side code는 따로 다룬다. 본문의 지역 변수가 패드에서 살아 있다고 그 구간을 함수 끝까지 늘이면, 사이의 모든 것이 그
슬롯을 못 쓴다. 그래서 본문 지역 변수의 구간은 본문 안에서 끝낸다. side code 안의 구간은 그곳에서 새로 시작하는 지역
변수에만 준다. 이 지역 변수들은 본문에서 살아 넘어온 지역 변수(`pinned`)의 슬롯을 모두 피한다.

지역 변수 위의 영역은 명령 하나 단위로 쓰고 버리는 scratch다(`takeScratch`, `:1368`). 시작점은 `liveTop()`(`:1353`), 곧
그 시점에 저장소가 살아 있을 수 있는 지역 변수들의 맨 위다. 이미 끝난 지역 변수의 슬롯은 덮어써도 되므로 프레임이 살아
있는 지역 변수만큼만 커진다. 레지스터에 있어야 하는 상수(`sub_ovf`의 오른쪽 피연산자 같은 것)와 호출 프레임이 여기
놓인다.

#### 예제로 보기: 레지스터 수명 추적

배정이 쓰는 것은 값의 lifetime이 아니라 저장소의 lifetime이다. 같은 계산을 이름 넷으로, 이름 하나로, 블록에 나눠 쓴 세
함수로 차이를 본다.

```cy
-- x04_lifetimes.cy
fn named(x int, y int) -> int:
    a := x * x
    b := a + y
    c := b * b
    d := c + 7
    return d - x

fn reused(x int, y int) -> int:
    a := x * x
    a += y
    a *= a
    a += 7
    return a - x

fn blocks(x int, y int) -> int:
    r := 0
    if x > 0:
        a := x * x
        b := a + y
        r = b * b
    if y > 0:
        c := r + 7
        r = c - x
    return r

print(named(3, 4))
print(reused(3, 4))
print(blocks(3, 4))
```

```
173
173
173
exit=0
```

```
--0 `fn named`
0:219 .chk_stk: ret=1, frame=11
0:222 .mul_ovf: %7 = %5 * %5 i64              # a
0:227 .add_ovf: %8 = %7 + %6 i64              # b
0:232 .mul_ovf: %9 = %8 * %8 i64              # c
0:237 .add_i16_ovf: %10 = %9 + 7 i64          # d
0:242 .sub_ovf: %0 = %10 - %5 i64
0:247 .ret:
--1 `fn reused`
0:251 .chk_stk: ret=1, frame=8
0:254 .mul_ovf: %7 = %5 * %5 i64
0:259 .add_ovf: %7 = %7 + %6 i64
0:264 .mul_ovf: %7 = %7 * %7 i64
0:269 .add_i16_ovf: %7 = %7 + 7 i64
0:274 .sub_ovf: %0 = %7 - %5 i64
0:279 .ret:
--2 `fn blocks`
0:283 .chk_stk: ret=1, frame=11
0:286 .const_16s: %7 = 0                      # r
0:289 .const_16s: %9 = 0                      # 상수 0은 scratch: liveTop은 조건 임시 %8 다음
0:292 .gt: %8 = %5 > %9
0:296 .jump_f: if (!%8) jmp @314
0:299 .mul_ovf: %9 = %5 * %5 i64              # a
0:304 .add_ovf: %10 = %9 + %6 i64             # b
0:309 .mul_ovf: %7 = %10 * %10 i64
0:314 .const_16s: %9 = 0
0:317 .gt: %8 = %6 > %9                       # 둘째 조건: 첫 조건의 %8을 다시 쓴다
0:321 .jump_f: if (!%8) jmp @334
0:324 .add_i16_ovf: %9 = %7 + 7 i64           # c: a가 쓰던 %9
0:329 .sub_ovf: %7 = %9 - %5 i64
0:334 .mov: %0 = %7
0:337 .ret:
```

`blocks`의 슬롯을 pc 구간별로 적으면 이렇다. `■`는 저장소가 배정 구간 안에 있다는 뜻이고, `s`는 명령 하나짜리
scratch이며, 빈칸은 비어 있다는 뜻이다. `%0`(반환)과 `%5` · `%6`(매개변수)은 함수 내내 고정이라 뺐다.

| pc | `%7` | `%8` | `%9` | `%10` |
|---|---|---|---|---|
| 286 | `r` ■ | | | |
| 289 ~ 296 | `r` ■ | 조건 1 ■ | s | |
| 299 | `r` ■ | (조건 1) ■ | `a` ■ | |
| 304 ~ 309 | `r` ■ | (조건 1) ■ | `a` ■ | `b` ■ |
| 314 ~ 321 | `r` ■ | 조건 2 ■ | s | |
| 324 ~ 329 | `r` ■ | (조건 2) ■ | `c` ■ | |
| 334 | `r` ■ | | | |

- `named`에서 `b`의 값은 pc 232가 마지막 읽기지만 `d`는 `%8`이 아니라 새 슬롯 `%10`을 받는다. 이름 있는 지역 변수의
  `storage_dead`는 블록 끝에 있고, linear scan은 그 구간만 본다. 값 활성을 쓰는 것은 합치기인데, `d = c + 7`은 복사가
  아니어서 후보가 아니다. 프레임은 11슬롯이고 `reused`는 8슬롯이다.
- 명령 수는 `named`와 `reused`가 같다. 중간 이름은 실행 명령을 늘리지 않고 프레임만 늘린다. 프레임이 커지는 비용은 깊은
  재귀에서 스택 상한(05장 4.7절)으로 나타난다.
- `blocks`의 괄호 친 `(조건 1)`은 구간 안의 빈틈이다. 조건 임시는 참 분기의 첫머리와 `if` 다음 블록에서 각각
  끝난다(`lowerIf`의 `killTemps`). 그래서 배치 순서로 이은 구간 하나가 참 분기 전체를 덮는다. 값은 이미 읽혔는데도 `a`가
  `%8`을 못 쓰고 `%9`로 밀린다. live range를 조각으로 나누는 linear scan이라면 이 슬롯을 돌려받고, 대신 구간 비교가
  복잡해진다.
- 블록이 끝난 뒤의 재사용은 된다. `c`는 `a`의 `%9`를, 둘째 조건은 첫째 조건의 `%8`을 받는다.

#### 합치기(`mir_coalesce.zig`)

복사 `d = s`에는 `mov` 하나의 비용이 든다. `d`와 `s`가 둘 다 필요한 지점에서 서로 다른 값을 담은 적이 없으면 둘은 같은
슬롯을 쓴다. 그러면 `bc_emit.push_mov`(`src/bc_emit.zig:1025`)가 자기 자신으로의 이동을 건너뛰어 `mov`가 사라진다. 파일
머리 주석이 규칙을 적는다.

- 간섭. 본문 위의 후진 데이터 흐름으로 값 활성을 구한다. 저장소가 아니라 "이 값이 나중에 필요한가"를 보는 것이다. 어떤
  지역 변수에 값을 쓰는 지점에 다른 지역 변수의 값이 살아 있으면 둘은 간섭한다. 그 쓰기가 바로 그 다른 지역 변수의
  복사이면 예외다. 이때는 둘의 값이 같다(Chaitin의 정의). 복사가 아닌 문장이 값을 쓰는 지역 변수는 그 문장이 읽는 지역
  변수와도 간섭한다. 목적지의 일부를 먼저 쓰고 피연산자를 마저 읽는 명령 열에서도 맞게 하려는 것이다.
- 주소가 잡힌 지역 변수(`&x`, `&x.f`)는 건드리지 않는다. 포인터를 통한 쓰기는 이 분석에 보이지 않는다.
- 그룹. 복사를 프로그램 순서로 보며 union-find로 묶고, 한 그룹의 어느 구성원도 다른 그룹의 구성원과 간섭하지 않을 때만
  합친다.
- 매개변수는 호출 규약이 준 슬롯을 지키므로 매개변수가 든 그룹은 그 슬롯을 쓴다. 매개변수 둘은 합치지 않는다. 포인터
  레이아웃(4.10절)은 매개변수를 한 번만 표시한다. 그래서 스택 포인터를 담을 수 있는지가 매개변수와 같고 그 표시 모양도
  같은 지역 변수만 매개변수에 붙는다.
- 복사로 치는 것은 `use`, 크기가 같은 타입 사이의 `bitcast`, 지역 변수 하나로 만든 한 필드짜리 struct다. `trunc`는
  아니다. 명령이 좁은 피연산자를 제자리에서 확장할 수 있어서, 슬롯을 나눈 더 넓은 값이 바뀔 수 있다.
- 복사에 든 지역 변수가 1,024개를 넘으면 나머지는 그대로 둔다(`max_locals`, `:32`). 간섭 표가 지역 변수 수의 제곱으로
  크기 때문이다.

합치기는 MIR을 고쳐 쓰지 않는다. 문장과 저장소 표시는 그대로 두고 배정만 바꾼다. 그래서 스택 이동 보정(4.10절)이 쓰는
"어느 지역 변수의 저장소가 살아 있는가"가 흐트러지지 않는다.

방출 쪽에도 작은 전달이 하나 있다. `t = <값>` 바로 뒤에 `x = move t`가 이어지면(`forwardLen`, `src/mir_bc.zig:1601`)
값을 처음부터 `x`의 자리에 만든다. 0.5.10의 destination-driven 생성(목적지를 위에서 내려 주는 `Cstr`)이 하던 일의 남은
조각이다.

6.1절의 main이 결과를 보여 준다. `print(n + m)`의 MIR에는 인라인 세 단계가 매개변수마다 만든 `_11 = copy _10`,
`_13 = copy _11`이 그대로 있다. 하지만 셋이 한 그룹이 되어 바이트코드에는 인자 슬롯으로 가는 `mov` 하나만 남는다.
0.5.10에서 같은 자리는 `mov` 셋이었다(6.1절).

#### 예제로 보기: 합쳐지는 복사와 남는 복사

복사 `a := n` 하나를 세 처지에 놓고 `mov`가 남는지를 본다.

```cy
-- x04_coalesce.cy
fn merged(n int) -> int:
    a := n
    b := a
    return b * 2

fn split(n int) -> int:
    a := n
    a += 1
    return a * n

fn fill(p &int, n int):
    for 0..n |i|:
        p.* += i * i + n * 2 - 1

fn escaped(n int) -> int:
    a := n
    fill(&a, 3)
    return a * 2

print(merged(5))
print(split(5))
print(escaped(5))
```

```
10
30
50
exit=0
```

```
--0 `fn merged`
0:238 .chk_stk: ret=1, frame=7
0:241 .const_16s: %6 = 2
0:244 .mul_ovf: %0 = %5 * %6 i64              # a · b · n이 모두 %5
0:249 .ret:
--1 `fn split`
0:253 .chk_stk: ret=1, frame=7
0:256 .mov: %6 = %5                           # a := n
0:259 .add_i16_ovf: %6 = %6 + 1 i64
0:264 .mul_ovf: %0 = %6 * %5 i64              # n의 옛 값이 필요하다
0:269 .ret:
...
--3 `fn escaped`
0:335 .chk_stk: ret=1, frame=13
0:338 .mov: %6 = %5                           # a := n
0:341 .addr: %11 = &%6
0:344 .const_16s: %12 = 3
0:347 .call: x04_coalesce.fill(%11..%13) 2
0:352 .const_16s: %7 = 2
0:355 .mul_ovf: %0 = %6 * %7 i64              # 피호출자가 바꾼 a를 다시 읽는다
0:360 .ret:
0:361 .ret:
```

| 함수 | `a`와 `n`의 관계 | 결과 |
|---|---|---|
| `merged` | `a`에 값을 쓰는 지점은 복사 자신뿐이고, 그때 둘의 값이 같다 | 한 그룹. `mov` 0개 |
| `split` | `a += 1`이 `a`에 값을 쓰는 지점에 `n`이 살아 있다(`a * n`) | 간섭. `mov` 1개 |
| `escaped` | 호출 뒤 `n`은 죽지만 `a`의 주소가 `fill`로 나간다 | 주소가 잡힌 지역 변수는 후보에서 빠진다. `mov` 1개 |

`escaped`에서 `n`은 복사 뒤에 다시 읽히지 않으므로 사람이 보면 `%5`를 그대로 써도 된다. 분석이 `&a`를 만나면 포기하는
것은 포인터를 통한 쓰기가 어느 지점의 쓰기인지 모르기 때문이다.

`fill`이 인라인될 만큼 작으면 사정이 달라진다. 그때는 `forwardAddrs`가 `p.*`를 `a`로 바꿔 주소 자체가 사라지고, `a`는
다시 합치기 후보가 된다. 6.8절의 `sum(&q)`가 그 경우다. 곧 인라인, 주소 전달, 합치기는 이 순서로 서로를 가능하게 한다.

#### 주소 전달(`mir_opt.forwardAddrs`)

MIR을 고쳐 쓰는 패스는 이것 하나다(`src/mir_opt.zig:52`). 지역 변수 `p`가 평생 한 지역 변수 `x`의 주소만
담으면(`p = &x`, 그 복사나 `bitcast`) `p.*.f`를 자리 `x.f`로 바꾼다. 그러면 생성기가 포인터를 거쳐 읽는 대신 `x`의
레지스터 필드를 직접 읽는다. 읽기가 모두 그렇게 바뀐 `p`는 쓰기까지 사라진다. 인라인된 `&x` 인자가 흔한 경우다(6.8절의
`sum(&q)`).

이 패스는 0.5.10의 `bc_param_pinned`가 하던 일을 일반화한 것이다. `bc_param_pinned`는 인라인 매개변수를 호출자 지역
변수의 레지스터에 직접 묶었다. 지역 변수 전체의 주소를 잡는 `Rvalue.borrow`(`&x`)가 본문에 하나도
없으면(`Body.local_addrs`가 거짓) 패스 자체를 건너뛴다. 필드의 주소(`&x.f`)만 잡는 본문도 건너뛴다.

#### 프레임 한도와 정책 넷

레지스터 피연산자가 16비트라 프레임은 65535슬롯까지다(`emit.max_frame_regs`, N-24). 호출 슬롯 배치는 어떤 꼴에서는
프레임을 줄이고 다른 꼴에서는 키운다. 그래서 프레임이 넘치면 그 함수의 출력을 `Snapshot`으로 되돌리고 다음 정책으로 다시
배정한다. 정책은 `pending_wants`와 `uncovered_needed` 두 스위치의 네 조합이다(`policies`, `src/mir_bc.zig:87`). 첫째가
예제에서 명령 수가 가장 적다.

넷이 모두 넘치면 'The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of
8 bytes. Keep large data in a slice (`[]T`).' 컴파일 오류다(6.11절, 실행 확인). 0.5.10에서는 같은 프로그램이 Zig
'integer overflow' panic을 일으켜 호스트가 죽었다.

#### 0.5.10까지의 구조(과거)

옛 `bc_gen.zig`는 모든 `gen_*`가 `(식, Cstr)`를 받아 `GenValue`를 돌려주는 destination-driven 단일 패스였다(Dybvig ·
Hieb · Butler의 기법, 3절과 10절). 목적지 제약 `Cstr`를 위에서 내리고 결과 위치를 올렸다. 레지스터는 `reg_end` 하나를
올리고(`reserve_reg`) 내려(`pop_regs`) 식 트리의 모양대로 재사용했다. 선언 중인 지역 변수에는 `fresh` 표시로 초기화식을
바로 썼다. liveness가 없었고, 그 대가가 인라인마다 인자를 새 임시에 복사하는 `mov` 사슬과 `a, b = b, a + b`의 남는
임시였다.

0.5.13의 `bc_emit.zig`에는 그 시절의 이름이 몇 개 남아 있다(`GenValue`, `Proc`당 `Block`, `bc_local_map`,
`reserve_local`). 매개변수 예약과 상수 방출만 쓰는 잔재이고 HANDOFF가 정리 대상으로 적어 두었다.

### 4.4 값이 슬롯 여러 개일 때와 레지스터 안의 레코드

지역 변수는 struct를 메모리 레이아웃 그대로 레지스터에 담는다. `Gen.locate`(`src/mir_bc.zig:1397`)가 자리의 projection을
따라가며 "레지스터에 있다"와 "메모리 `ptr + off`에 있다" 가운데 하나를 돌려준다.

- 필드가 8바이트 정렬이고 크기가 8의 배수면 레지스터 `base + offset/8`을 직접 쓴다. 0.4.3의
  `project_bc_register_fields.md`가 들인 규칙이 MIR로 옮겨 온 것이다.
- 1 · 2 · 4바이트 필드(`bool` 등)는 레지스터 위쪽 바이트가 정의되지 않는다. 그래서 지역 변수의 주소(`addr`)를 scratch에
  얻어 메모리 경로로 읽고 쓴다.
- `deref` 뒤의 자리는 포인터 뒤이므로 언제나 메모리다.

6.8절이 두 경로를 한 프로그램에서 보여 준다.

좁은 정수(`i8` ~ `i32`)도 슬롯 하나를 통째로 쓰고 위쪽 비트는 정의되지 않는다. `trunc`는 명령을 내지 않고, 폭이 중요한
소비 지점에서 확장한다.

- 비교(`genCompare`, `:2001`)
- 부호 없는 나눗셈, 나머지, 논리 시프트(`widthBin`, `:1981`)
- 부호 있는 나눗셈(`genBinop`의 `.idiv` 분기, `:1955`)
- 산술 시프트(`asr`의 `bits` 피연산자)
- 0.5.0부터는 overflow 검사 명령 자신(`bits` 피연산자로 `sextBits` 후 검사, 4.6절)

이것은 "정규화는 생산자가 아니라 소비자가" 하는 규약이다. 합치기가 `trunc`를 복사로 치지 않는 이유가 이 규약이다(4.3절).
Wasm은 `i32`를 별도 타입으로 두어 이 문제가 없고, LLVM IR은 `i32`가 원래 32비트라 레지스터 위쪽은 백엔드의 일이다.

wasm32 빌드에서는 포인터가 4바이트라 같은 규약이 포인터에도 적용된다. 포인터의 비교와 none 검사가 위 절반까지 보던
결함(N-99)이 있었는데, MIR이 프레임을 다르게 놓으면서 드러나 0.5.12에서 고쳐졌다(기록 인용, `project_mid_ir.md` "wasm32
덮기").

struct를 좁은 필드와 함께 메모리 경로로 초기화할 때는 필드 사이의 빈 바이트를 `memsetz`로 0으로 채운다(`push_zero_gaps`,
`src/bc_emit.zig:1427`. 6.8절의 `Flag`). 0.5.10에서 등록부 O-21로 올랐던 "좁은 필드가 든 워드의 나머지 바이트가
초기화되지 않는다"를 고친 것이다. 6.8절 덤프의 `memsetz: [%9+1..8] = 0`으로 실행 확인했다. 0.5.10 바이너리의 같은
덤프에는 `store_8`만 있다.

#### 예제로 보기: `sext`가 붙는 자리

"정규화는 소비자가 한다"는 규약에서 `sext`가 어느 명령 앞에 생기고 어디에는 생기지 않는지 본다.

```cy
-- x04_narrow.cy
fn avg(a i8, b i8) -> i8:
    return a.wrapping_add(b) / i8(2)

fn less(a i8, b i8) -> bool:
    return a.wrapping_add(b) < a

fn wide(a i8, b i8) -> int:
    return int(a) + int(b)

print(avg(100, 100))
print(less(100, 100))
print(wide(100, 100))
```

```
-28
true
200
exit=0
```

```
--0 `fn avg`
0:250 .chk_stk: ret=1, frame=9
0:253 .add: %7 = %5 + %6                      # 100 + 100 = 200. 슬롯에는 200이 그대로 있다
0:257 .const_16: %8 = 2
0:260 .sext: %7 = sext(8, %7)                 # 나눗셈이 읽기 직전에 -56으로
0:264 .sext: %8 = sext(8, %8)
0:268 .idiv: %0 = %7 / %8
0:273 .ret:
--1 `fn less`
0:277 .chk_stk: ret=1, frame=9
0:280 .mov: %8 = %5
0:283 .add: %7 = %8 + %6
0:287 .sext: %7 = sext(8, %7)
0:291 .sext: %5 = sext(8, %5)                 # 매개변수 슬롯을 제자리에서 확장한다
0:295 .lt: %0 = %7 < %5
0:299 .ret:
--2 `fn wide`
0:303 .chk_stk: ret=1, frame=9
0:306 .sext: %7 = sext(8, %5)                 # int(a): 넓히는 변환
0:310 .sext: %8 = sext(8, %6)
0:314 .add_ovf: %0 = %7 + %8 i64
0:319 .ret:
```

- `wrapping_add`는 64비트 `add` 하나로 끝난다. 결과 슬롯의 위쪽 비트는 `i8`의 값이 아니다(200). `sext` 없이 나누면
  `avg`가 `100`이 되고, 비교하면 `less`가 `200 < 100`, 곧 `false`가 된다. 05장 4.6절의 F-82가 이 `sext`를 빠뜨린
  결함이었다.
- `less`의 `sext: %5 = sext(8, %5)`는 피연산자의 슬롯을 제자리에서 고친다. 4.3절이 `trunc`를 복사로 치지 않는 이유가
  여기 있다. `n i64`와 `i8(n)`이 한 슬롯을 쓰면 이 `sext`가 `n`의 위쪽 비트를 지운다.
- 상수 `2`에도 `sext`가 붙는다. `widthBin`과 `.idiv` 분기는 피연산자가 상수인지 보지 않는다. 덤프에서 바로 보이는 남는
  명령이고, 상수를 이미 확장된 꼴로 실으면 지울 수 있다.
- 생산자가 정규화하는 규약이라면 `sext`가 `add` 뒤에 붙고 소비자 쪽은 깨끗해진다. 어느 쪽이 싼지는 한 값이 몇 번
  소비되는가에 달렸다. `a.wrapping_add(b).wrapping_mul(c)` 같은 사슬에서는 소비자 쪽이, 한 번 만든 값을 여러 번 비교하는
  루프에서는 생산자 쪽이 유리하다.

### 4.5 호출 규약: 호출자의 임시 영역이 피호출자의 프레임이 된다

```
 호출자 (fp = F)                                 피호출자 (chk_stk 이후 fp' = F + b - r)
 F[b-r..b-1]  반환 슬롯                     ═▶  fp'[0..r-1]   %0.. 반환 슬롯
 F[b+0]       callinfo     (CALL이 씀)      ═▶  fp'[r+0]
 F[b+1]       반환 pc      (CALL이 씀)      ═▶  fp'[r+1]
 F[b+2]       호출자 fp    (CALL이 씀)      ═▶  fp'[r+2]
 F[b+3]       callee 슬롯 (클로저 · trait)  ═▶  fp'[r+3]
 F[b+4..]     인자                          ═▶  fp'[r+4..]  매개변수
                                                 fp'[...]      지역 · scratch
```

이 규약은 0.5.10과 같다. 바뀐 것은 호출자가 프레임을 놓는 방법이다. 세 주체가 나눠 한다.

1. 호출자의 생성기(`Gen.genCall`, `src/mir_bc.zig:2179`): 호출 프레임의 모양은 `FrameShape`(`:349`)다. 반환 슬롯, 호출
   정보 슬롯 4개(`CALL_ARG_START`, `src/vm.h:66`), 인자로 이루어진다. trait 객체의 수신자나 extern 함수 포인터가 있으면
   인자 앞에 한 슬롯이 더 있다. 프레임은 scratch 영역(`liveTop` 위)에 잡고 인자를 그 슬롯으로 옮긴다(`moveTo`).
2. `CALL`(`src/vm.c:986`): `CHECKPOINT()` 후 fp를 `base`로 옮긴다. 이어서 callinfo, 반환 pc, 호출자 fp 셋을 쓴 뒤 u48
   주소로 뛴다.
3. 피호출자의 첫 명령 `CHK_STK`(`src/vm.c:971`): fp를 `ret_size`만큼 당겨 반환 슬롯이 프레임 맨 앞(`%0`)이 되게 한다.
   `stack + frame_size >= stack_end`면 `RES_STACK_OVERFLOW`로 빠지고, Zig 쪽이 스택을 키운 뒤 같은 `chk_stk`를 다시
   실행한다. 반환 슬롯은 0으로 채우지 않는다. `a = foo(&a)`에서 인자가 그 슬롯을 읽을 수 있기 때문이다(주석,
   `src/vm.c:977-978`). 6.4절의 `dump_frame`이 `%0`에 남은 쓰레기 값을 보여 준다.

반환은 복귀 정보만 읽는다. `RET_0` · `RET` · `RET_N n`(`src/vm.c:1066-1084`)은 각각 반환 슬롯 0 · 1 · n개 위의 반환 pc와
호출자 fp를 읽는다. 값은 이미 `%0..`에 있다.

#### 예제로 보기: 세 프레임이 겹친 스택

main → `mid` → `leaf`로 이어지는 호출에서 매개변수의 주소가 main의 지역 변수 `m`에서 몇 슬롯 떨어졌는지 찍고, 그 값을
덤프의 슬롯 번호와 맞춘다. 주소의 차이만 쓰므로 출력은 실행마다 같다.

```cy
-- x04_overlap.cy
fn leaf(a int, b int, base r64) -> int:
    print('leaf.a = base + %{int(as[r64] *a - base) / 8}')
    print('leaf.b = base + %{int(as[r64] *b - base) / 8}')
    return a + b

fn mid(x int, base r64) -> int:
    print('mid.x  = base + %{int(as[r64] *x - base) / 8}')
    y := x * 2
    z := leaf(y, x, base)
    return z + 1

m := 5
base := as[r64] *m
print(mid(m, base))
```

```
mid.x  = base + 7
leaf.a = base + 14
leaf.b = base + 15
16
exit=0
```

호출 부분만 발췌한 덤프다.

```
--start
0:88 .const_16s: %1 = 5                       # m
0:91 .addr: %2 = &%1                          # base
0:94 .mov: %8 = %1
0:97 .mov: %9 = %2
0:100 .call: %3 = x04_overlap.mid(%8..%10) 1
...
--1 `fn mid`
0:666 .mul_ovf: %12 = %5 * %13 i64            # y를 처음부터 leaf의 첫 인자 자리에
0:671 .mov: %13 = %5
0:674 .mov: %14 = %6
0:677 .call: %7 = x04_overlap.leaf(%12..%15) 0
0:682 .add_i16_ovf: %0 = %7 + 1 i64
```

main의 fp를 슬롯 0으로 놓고 세 프레임을 한 배열 위에 그리면 이렇다.

```
 슬롯   main (fp = 0)     mid (fp = 3)         leaf (fp = 10)
  1     %1  m
  2     %2  base
  3     %3  반환 받을 곳   %0  반환
  4                       %1  callinfo
  5                       %2  반환 pc
  6                       %3  main의 fp
  7                       %4  callee
  8     %8  인자 m         %5  x                                    ← mid.x  = base + 7
  9     %9  인자 base      %6  base
 10                       %7  z                %0  반환
 11                       %8                   %1  callinfo
 12                       %9                   %2  반환 pc
 13                       %10                  %3  mid의 fp
 14                       %11                  %4  callee
 15                       %12 y                %5  a                ← leaf.a = base + 14
 16                       %13 인자 x           %6  b                ← leaf.b = base + 15
 17                       %14 인자 base        %7  base
```

- 덤프의 `call: %N = f(..)`에서 `%N`이 곧 피호출자의 `%0`이다. 그래서 프레임의 fp는 호출자의 fp에 `N`을 더한 값이고(0 +
  3, 3 + 7), 매개변수는 그 fp에서 `r + 4 = 5`슬롯 뒤에 있다. 기준 주소 `base`는 슬롯 1의 주소이므로 출력은 8 − 1, 15 −
  1, 16 − 1이다.
- `mid`의 지역 변수 `y`와 `z`에는 자기 슬롯이 따로 없다. `y`의 슬롯이 `leaf`의 `a`이고 `z`의 슬롯이 `leaf`의 반환
  자리다. 명령으로 남은 복사는 호출 뒤에도 살아 있거나 매개변수로 고정된 값(`x`, `base`)뿐이다.
- 겹치는 것은 인자와 반환만이 아니다. 피호출자의 프레임은 호출자의 끝난 임시 위에도 놓인다. 이 덤프에서 `mid`의 프레임
  크기는 38이지만 `leaf`는 그 끝이 아니라 7번 슬롯에서 시작한다. `mid`의 `print`가 쓰던 큰 임시 영역이 호출 시점에는
  끝나 있기 때문이다. 그래서 재귀 한 단계가 먹는 스택은 `frame`이 아니라 `call`의 `%N`으로 읽어야 한다. 05장 4.7절의
  `x05_host_stack.c`가 이것을 실측한다.

#### 값을 처음부터 호출 슬롯에 둔다

0.5.10은 호출 직전에 예약한 임시에 인자를 계산했으므로 인자가 자연히 프레임 안에 놓였다. MIR에서는 인자가 이름 있는 지역
변수나 임시이고 배정이 따로 돈다. 그대로 두면 호출마다 `mov`가 붙는다. `wantFrameSlots`(`:1065`)가 이 문제를 배정
단계에서 푼다.

- 호출의 목적지 지역 변수에는 그 호출의 반환 슬롯을 준다(`Want.dest`). 슬롯은 그 변수가 든 그룹의 대표에게 준다. 조건은
  둘이다. 첫째, 그룹의 옛 값이 cancel pad에서 필요하지 않아야 한다. 피호출자가 취소되기 전에 슬롯을 쓸 수 있기 때문이다.
  둘째, 그룹의 구성원 누구도 주소가 잡히지 않았어야 한다. `s = f(&s)`에서는 피호출자가 반환 전에 슬롯을 쓰고, 그 뒤에
  도는 소멸자가 포인터로 지역 변수를 읽을 수 있다.
- 호출 뒤에 필요 없는 인자 그룹에는 그 인자의 슬롯을 준다. 피호출자가 인자 레지스터를 소유하기 때문이다.
- 앞 호출의 결과가 뒤따르는 호출의 인자이면 인자 슬롯이 반환 슬롯을 이긴다. 그러면 앞 호출의 프레임이 그 자리에서
  시작해, 결과가 곧장 다음 호출의 인자 슬롯에 쓰인다.

생성할 때는 `frameStart`(`:1202`)가 두 가지를 확인한다. 원한 슬롯에 값이 있어야 하고, 그 위에 호출 뒤에도 필요한 살아
있는 지역 변수가 없어야 한다. 둘 다 맞으면 프레임을 그 자리에 놓고 `mov` 없이 호출한다. 아니면 첫 빈 레지스터에서
프레임을 시작하고 값을 옮긴다.

`mov` 없이 호출하는 예는 6.1절의 `print` 인라인이다. `int_fmt`의 결과 `%8..%10`이 그대로 `prints_`의 인자 슬롯이라 두
호출 사이에 `mov_3`이 없다. 6.2절의 `x := tri(10)`에서는 지역 변수 `x`(`%1`)가 반환 슬롯이라 호출이
`call: %1 = tri(%6..%7)`이다.

callinfo는 `retFlag | (call_inst_off << 1) | (stack_size << 8)`이다(`VALUE_CALLINFO`, `src/vm.h:48`). `CALL`은
`CALL_INST_LEN`(5, `src/vm.h:61`)을 넣으므로 6.4절의 `info=10`은 `5 << 1`이다. 스택을 거슬러 올라갈 때는 `반환 pc - 5`로
호출 명령 자신의 pc를 복원하고, 그 pc로 디버그 심볼, 포인터 레이아웃, cancel 패드를 찾는다. 즉 호출 명령의 pc가 모든
부가 표의 공통 키다.

#### 호출 명령

| 명령 | 길이 | 대상이 정해지는 때 | 쓰임 | MIR `Callee` |
|---|---|---|---|---|
| `call base, u48` | 5 | 컴파일 때(재배치) | 사용자 함수, 몸체가 있는 `#[extern]` 함수 | `func` |
| `call_host base, u48` | 5 | 컴파일 때(호스트 함수 포인터) 또는 런타임 재배치(extern) | `#[bind]` 호스트 함수, 몸체가 없는 extern 함수, extern 함수 포인터 | `func`, `extern_ptr` |
| `call_ptr base` | 2 | 실행 때. callee 슬롯(`base+3`)이 주소, 최상위 비트가 1이면 호스트 | `fn` 포인터 값 | `ptr` |
| `call_union base` | 2 | 실행 때. callee 슬롯이 힙 `Func` 객체 | `Func[Fn]`, 클로저 | `func_union` |
| `call_trait base, idx` | 3 | 실행 때. callee 슬롯이 vtable id, 인자 0이 구현체 | `Dyn[Trait]` 메서드 | `trait` |

`gen_next` · `gen_end` · `fiber_resume`도 MIR에서는 `call` terminator이지만 호출 프레임을 쓰지 않는다. generator의
프레임은 scratch 위에서 돌고(`genGenCall`, `:2156`), fiber는 자기 스택에서 돈다.

`CALL_HOST`(`src/vm.c:998`)는 VM 프레임의 모양을 흉내 낸다. `stack[base..base+2]`에 호스트 callinfo, pc, fp를 쓰고
`t->c.pc = NULL`로 둔 뒤 C 함수를 부른다. 호스트가 `RET_AWAIT`를 돌려주면 eval 전체를 멈추고, 재개할 때 같은 명령을 다시
실행한다. `RET_FIBER_AWAIT`를 돌려주면 현재 fiber만 내려놓는다. 이 두 분기가 07장의 colorless await를 VM 명령 하나로
구현하는 자리다.

0.5.7부터 `call_host` 뒤에 `chk_err_set`(6유닛)이 붙을 수 있다(`push_chk_err_set`, `src/bc_emit.zig:507`). 닫힌 error
set을 돌려주는 `#[bind]` 함수에서는 호스트가 집합 밖 이름을 낼 수 있다. 그래서 `zCheckErrSet`으로 이름을 확인하고, 집합
밖이면 panic한다(`src/vm.c:2014`). 반환 타입이 `E!T`면 결과의 tag가 오류일 때만 확인하고, `E`면 늘 확인한다. 02장의
원칙은 error set이 Zig처럼 정적 정보뿐이라는 것이고, 신뢰 경계인 FFI에만 런타임 검사를 두었다.

0.5.10에서는 이 검사가 직접 호출에만 붙어, 같은 호스트 함수를 함수 값으로 부르면 집합 밖 이름이 통과했다(등록부 O-15).
0.5.11부터는 함수 값, 함수 union, trait 호출 뒤에도 붙는다(`push_chk_err_set_dyn_reg`, `:518`). 이때 켜지는 피연산자의
모드 비트 2는 값을 거친 호출이고 피연산자가 `*cy.Func`가 아니라 반환 타입이라는 뜻이다(코드 판독: `genCall`의 `.ptr` ·
`.func_union` · `.trait` 분기, `src/mir_bc.zig:2236-2247`). 결과를 버리는 호출(`dest == null`)은 여전히 검사하지 않는다.

std와 core에는 닫힌 집합을 돌려주는 `#[bind]`가 없어 CLI만으로는 이 명령을 덤프에서 볼 수 없다. 보려면 임베딩 호스트가
그런 함수를 등록해야 한다(08장).

### 4.6 정수 overflow 검사 명령 (0.5.0)

0.5.0(`b38209a3`, 2026-11-26, `project_int_overflow.md`)은 부호 있는 정수의 `+ - * **`, 단항 `-`, `/`의 결과가 타입에
들어가지 않으면 'Integer overflow.'로 panic하게 했다. 바이트코드 쪽 결정은 세 가지다.

1. 검사 명령을 따로 둔다. `add_ovf` · `sub_ovf` · `mul_ovf`(d, a, b, bits, 5유닛), `add_i16_ovf`(d, a, imm, bits,
   5유닛), `neg_ovf`(d, a, bits, 4유닛)다. `idiv`에는 `min / -1` 때문에 `bits`를 더했다. 넘치면 감기는 `add` · `sub` ·
   `mul` · `neg`는 그대로 남아 raw 정수(`r64` 등)와 주소 계산이 쓴다.
2. 고르는 기준은 결과 타입이다. MIR의 `add` · `sub` · `imul` · `neg`는 타입을 보고 갈린다.
   `emit.ovfBits`(`src/bc_emit.zig:590`)가 `.int` 종류면 폭을 돌려주고, `Gen.genBinop`(`src/mir_bc.zig:1899`)이 검사
   명령을 고른다. 언제나 감겨야 하는 덧셈과 뺄셈(range `for`의 카운터)은 MIR에 `wadd` · `wsub`로 따로 있다. 원소 주소
   `base + index * scale`은 `Rvalue.offset`이 되어 검사 없는 `add_mul_i16` 한 명령이 된다.
3. VM은 폭 하나로 모든 부호 있는 정수를 다룬다(`INT_OVF_BINOP`, `src/vm.c:341`). 피연산자를 `bits`에서 부호
   확장하고(`sextBits`, `:302`), `__builtin_*_overflow`를 거친 뒤 `fitsBits`(`:308`)로 폭을 다시 검사한다. 그래서
   `i32`의 덧셈도 같은 `add_ovf`이고 덤프에 `i32`가 찍힌다(6.3절).

상수 접기(`fold_const_int`, `src/sema_expr.zig:2991`)는 넘치는 `int` 식을 접지 않고 남겨 런타임 명령이 panic하게 한다.
비용은 결정 문서가 적은 대로 둘이다. `s += 1` 한 문장이 4유닛(`add_i16`)에서 5유닛(`add_i16_ovf`)이 됐고, 분기 하나가
더해졌다.

다른 언어의 선택은 이렇다.

- Rust: release 프로필의 기본값이 `overflow-checks = false`라 감긴다. dev 프로필은 panic한다.
- Swift: `-Ounchecked`가 아니면 늘 trap한다.
- Zig: Debug와 ReleaseSafe에서만 검사한다. ReleaseFast와 ReleaseSmall에서는 undefined behavior다.
- Nim: `--overflowChecks` 스위치로 정한다. `-d:danger`는 모든 런타임 검사를 끈다.

Cyber는 빌드 모드가 하나라 늘 켠다.

`x - 1`에는 즉치형이 없다. `genBinop`은 `add` · `wadd`의 64비트 상수 피연산자만 `add_i16(_ovf)`로 바꾼다(−32768 ~
32767). `sub`는 `const_16s` + `sub_ovf` 두 명령이다(6.3절, 실행 확인). 음수 상수도 짧은 명령을 쓰지 못한다.
`const_16s`가 0..32767만 받으므로(`genConstInt`, `src/bc_emit.zig:1330`) `-1`은 6유닛 `const_64`다.

### 4.7 제어 흐름, 점프, 재배치

명령 단위는 `Inst = packed struct { val: u16 }`(`src/bytecode.zig:826`)이고 하위 바이트가 opcode다. 0.5.10까지는 상위
바이트에 "목적지가 임시"라는 힌트 비트(`0x100`)가 있었다. JIT의 잔재였던 이 비트는 0.5.11에서
지워졌다(`docs/releases/0.5.11.md`. 코드 판독: `initOpCode2` · `temp_dst`가 없다).

피연산자 폭은 VM의 읽기 매크로가 정한다(`src/vm.c:461-463`).

| 폭 | 유닛 | 쓰는 명령 |
|---|---|---|
| u16 | 1 | 레지스터, 즉치 i16, 점프 오프셋, 메모리 오프셋 |
| u32 | 2 | `const_32`, `nop32` |
| u48 | 3 | `call`, `call_host`, `fn_vm`, `fn_host`, `closure`의 주소, `chk_err_set`의 `*Func` 또는 `*Type`, `global_addr`의 `*Sym` |
| u64 | 4 | `const_64`, `const_str`(포인터 48비트 + 길이 16비트), `and_64`, `nops`, `global_addr`의 주소 |

점프 오프셋은 점프 명령 자신의 pc를 기준으로 한다. `jump`의 오프셋은 부호 있는 i16이고, 0 이하이면
`CHECKPOINT()`(인터럽트 플래그와 fuel 감소)를 실행한다(`src/vm.c:924`). `jump_f` · `jump_t`의 오프셋은 부호 없는 u16이라
앞으로만 간다. 그래서 모든 루프의 back edge와 모든 `call`이 safepoint다. safepoint는 GC 런타임에서 온 용어로, 실행 중인
코드가 런타임의 요청을 확인하고 멈출 수 있는 지점을 말한다. 이 불변식은 MIR 결정의 항목 5가 명시적으로 지킨 것이다.

MIR에서 점프는 블록 사이의 간선이고, 명령은 배치가 정한 뒤에 나온다(`Gen.genTerm`, `src/mir_bc.zig:2053`).

- `goto`가 배치상 다음 블록을 가리키면 명령이 없다(`jumpTo`, `:2346`).
- 지금 낮추기가 만드는 `switch_`는 분기가 하나인 `bool` 판정뿐이다(`cases.len != 1`이면 `error.Unexpected`). 다음 블록이
  참 분기면 `jump_f` 하나를 낸다. 아니면 `jump_t`를 내고 필요하면 `jump`를 덧붙인다. 분기가 여럿인 `switch` 문은
  낮추기가 비교와 `switch_`의 사슬로 편다. 점프 표 명령은 없다.
- 이미 놓인 블록으로 가는 간선은 뒤로 가는 `jump`다(`Chunk.pushJumpBackTo`, `src/chunk.zig:796`). CHECKPOINT가 달리므로
  디버그 심볼을 갖는다. 아직 놓이지 않은 블록으로 가는 점프는 `Fixup`(`src/mir_bc.zig:356`)으로 적어 두고, 본문을 다 낸
  뒤 `genBody`가 한꺼번에 채운다.
- 채울 때 모든 거리가 `checkJump`(`src/chunk.zig:769`)를 거친다. 한도를 넘으면 'The function body is too large. A jump
  can span at most 32767 bytecode slots. Move part of the body into another function.' 컴파일 오류를 낸다(0.4.4
  `8560b025`, F-09). 전에는 Zig의 `@intCast`가 panic하거나, 32768 ~ 65535 슬롯을 앞으로 가는 `jump`를 VM이 음수로 읽어
  세그폴트가 났다. 조건 점프의 한도는 65535다(`max_cond_jump`, `:767`). generator의 `ret_gen` · `ret_y`에 드는 재개
  오프셋도 같은 방식으로 채우고 검사한다(`checkResumeOffset`, `src/mir_bc.zig:2377`).

`break` · `continue`는 낮추기에서 이미 간선이 됐다(대상 블록은 `Scope.brk` · `cont`). 그래서 0.5.10의 `blockJumpStack`과
블록 끝 패치는 사라졌다.

`call`의 대상 주소는 상호 재귀나 다른 청크의 함수 때문에 생성 시점에 모른다. `emit.pushCall`(`src/bc_emit.zig:1361`)이
`Relocation{.func, pc, func}`을 남기고 u48을 0으로 두면, 모든 청크를 생성한 뒤 `finishAll`이 `static_pc`를 써 넣는다.
몸체가 없는 extern 함수와 extern 함수 포인터 디스패처는 `rt_relocations`로 런타임에 채운다. 몸체가 있는 `#[extern]`
함수를 직접 부르면 사용자 함수처럼 `call`과 보통의 재배치를 쓴다(N-104).

전역 변수의 주소도 재배치 대상이다. 0.5.11부터 관리 타입(힙 값을 담는 타입) 전역 변수의 주소는 `const_64`가 아니라
`global_addr`(9유닛) 명령으로 얻는다(`pushGlobalAddr`, `:426`). 그 전역 변수는 main 스레드의 것이라, 이 명령이 spawn
스레드에서 실행되면 panic한다(`src/vm.c:2029`, `project_spawn_globals.md`). spawn 스레드와 전역 변수에 관한 등록부의 두
항목(O-1 · O-2)을 닫은 장치다(07장).

정수 상수는 명령 안의 즉치이고 상수 풀이 없다. 쓰이지 않던 풀은 0.4.4 `7a7ee183`에서 지웠다(F-61).

문자열 리터럴은 `getOrPushConstString`(`src/bytecode.zig:129`)이 내용으로 중복을 없앤 0 종료 복사본을 만든다.
`pushConstString`(`src/bc_emit.zig:493`)은 그 포인터의 하위 48비트와 길이 16비트를 u64 하나에 합쳐 `const_str`에 넣는다.
VM은 `buf = NULL`인 정적 `String`을 만든다. 소유 버퍼가 없어 해제할 것도 없다. 길이가 16비트이므로 0.4.4(`10f8290b`,
F-24)부터 65535바이트를 넘는 리터럴은 'The string literal is too long. ...' 컴파일 오류다(6.11절).

### 4.8 ownership 해제의 삽입 결과

무엇을 언제 해제하는지는 여전히 sema가 정한다(06장). 낮추기는 트리 IR의 `release` 문과 `@destruct` 호출을 MIR로 옮길
뿐이다. drop 위치를 MIR 위에서 다시 계산하는 패스(drop elaboration)는 계획의 3단계이고 아직 없다.

- 힙 박스(`^T`): `drop` terminator가 된다. `Gen.genDrop`(`src/mir_bc.zig:2264`)이 `release reg, off`(또는
  `release_opt`)를 내고, 바로 뒤에 `mov` + `call @deinitObject[T]`를 둔다. `RELEASE`(`src/vm.c:945`)는 rc를 줄이고, 0이
  아니면 `off`만큼 건너뛰어 소멸자 호출을 생략한다. 덤프의 `release: %6.rc -= 1; jmp 11`이 그것이다(6.5절). 정상
  경로에는 분기 하나와 호출 하나가 남는다. `drop`이 terminator인 이유는 소멸자가 스크립트 코드를 돌 수 있기 때문이다. 그
  안에서 fiber가 멈출 수 있으므로 그 지점에 cancel 간선이 필요하다.
- 값 타입 지역 변수: `addr` + `call core.@destruct[T]`다. `str`은 intrinsic이라 `addr` + `dtor_str` 한 쌍이다.
- 소멸자 안: 0.5.8의 alias exclusivity(06장)가 `@destruct[Res]` 안에 `@borrow_push` · `@borrow_pop` 호스트 호출을
  넣는다(6.5절 덤프, 실행 확인). 사용자 `@deinit`이 빌린 값을 다른 경로로 수정하지 못하게 하는 런타임 표 검사다.
  0.5.16 뒤에는 이 둘이 VM 명령 `borrow_mark` · `borrow_end`다(`docs/decisions/project_vm_fast_calls.md`).

인라인 규칙 하나가 해제 코드와 얽힌다. `never`를 돌려주는 호출로 끝나는 문장 목록은 오류 경로다. 낮추기는 이런 목록에서
`cold_depth`를 올려 그 안의 호출을 인라인하지 않는다(`inline_policy.stmts_end_in_never`, `src/inline_policy.zig:11`.
`lowerStmts`, `src/mir_lower.zig:269`). 0.4.3에서 재어 보니 펼쳐진 바이트코드의 69%가 `panic` 바로 뒤의 실행되지 않는
`@destruct`였기 때문이다(`project_bc_inline.md` 4 · 5단계).

### 4.9 cancel pad: 정상 경로에 명령을 더하지 않는 취소

fiber가 `suspend` · `await` · 호출 중에 멈춰 있을 때 `Fiber.cancel()`은 나머지 코드를 실행하지 않고 지역 변수만 정리해야
한다(0.4.9, `project_coroutines.md` "취소 구현"). 구현은 표 기반이고, 이 정리 경로는 MIR에서 CFG의 간선이다.

1. sema(`semaCancelPad`, `src/sema_call.zig:884`)가 호출 · `suspend_` · `await_` IR 노드마다 정리 문장 목록을 만들어,
   노드 주소를 키로 `Chunk.cancel_pads`에 넣는다. 정리 문장 목록은 그 지점에 살아 있는 지역 변수의 소멸과 `ret`이다. 식
   중간에서 값을 소유한 임시는 `seq_pending`이 지역 변수로 끌어올린다. 식 모양 때문에 덮지 못한 임시는 취소 때 누수된다.
   이중 해제는 아니다(8절 4).
2. 낮추기(`lowerCancel`, `src/mir_lower.zig:1779`)가 지점의 terminator에 `Cancel`을 붙인다. 값은 셋 중 하나다.
   - `none`: 표에 항목이 없다. main 블록과 패드가 없는 지점이다.
   - `keep`: 프레임이 끝까지 돈다. 소멸 루틴과 패드 안의 모든 호출이다.
   - `pad(B)`: 정리 블록으로 간다.

   패드 블록은 그 지점의 지역 변수 대응(`ir_locals`)으로 정리 문장을 낮춘 것이고 `cancel_return`으로 끝난다. 정리 문장
   목록, 지역 변수 대응, 이어질 패드가 모두 같은 지점은 블록 하나를 함께 쓴다(`Lowerer.pads`).
3. 생성기는 패드 블록을 side code로 본문 뒤에 놓는다(4.2절). 본문을 다 낸 뒤에는 지점마다 `cancel_table`에
   `{지점 pc, 패드 pc 또는 keep}`을 넣는다(`genBody` 끝, `src/mir_bc.zig:636-645`). 패드는 지점이 나온 순서로 놓이므로
   표는 pc 순이다. 패드 안에서는 인라인하지 않는다(`inlineCost`가 `in_pad`면 null).
4. 런타임의 `Thread.unwindFiber`(`src/thread.zig:655`)가 멈춘 fiber의 프레임을 위에서부터 걸으며 각 프레임의 반환
   주소(`base[1]`)와 `Fiber.pc`를 패드로 바꾸고, fiber를 한 번 resume한다. 그러면 패드들이 차례로 돌아 `FIBER_END`에
   닿는다.

지점 pc는 명령 종류마다 다르다. 호출은 호출 명령의 pc이고, `suspend`는 다음 명령의 pc다(`Fiber.pc`가 그것이다).
`await`는 명령 자신의 pc이고, 재개할 때 그 명령을 다시 실행한다. 덤프에서 함수 끝에 `ret`이 여러 번 나오는 이유는 본문
뒤에 놓인 이 패드들이다.

0.5.10과 달라진 것은 패드의 수와 모양이다(실행 확인).

- 공유가 늘었다. `print[int]`는 호출 지점이 셋(`int_fmt`, `prints_` 둘)인데, 0.5.10은 빈 패드 셋(`ret_0` 넷)을 냈고
  0.5.13은 하나(`ret_0` 둘)를 낸다. 이제는 연속한 지점만이 아니라 같은 정리를 하는 모든 지점이 블록을 함께 쓴다.
- 인라인된 본문의 패드는 사슬이 아니라 점프다. 인라인 안의 지점이 취소되면 인라인된 본문의 지역 변수를 정리한 뒤 그 호출
  자리의 패드로 `jump`한다(`Pad.next`). 6.10절 `steps`의 `jump: jmp @593`이 그것이다. 한 VM 프레임 안의 일이라 반환
  주소를 고칠 필요가 없다.
- 패드 하나의 크기는 커졌다. 패드는 side code라 호출 프레임을 본문의 살아 있는 지역 변수(`pinned`) 위에 놓고 값을
  옮긴다. 그래서 본문에서는 `addr` + `call`인 소멸이 패드에서는 `addr` + `mov` + `call`이다. 6.5절의 `work`는 본문
  109유닛 뒤에 패드 6개 120유닛이 붙는다(0.5.10은 본문 121유닛 뒤 패드 6개 93유닛).

정상 실행 경로의 명령 수는 그대로이고, 비용은 코드 크기와 컴파일 시간으로 옮겨 갔다. 결정 문서는 `use os` + `print(1)`의
컴파일에서 `semaCancelPad`가 약 1.1 ms를 쓴다고 적는다(`project_startup_compile_cost.md`, 기록 인용).

C++ landing pad와의 차이는 3.6절에 적었다. 하나를 더하면, 패드는 지점의 레지스터 상태를 그대로 쓴다. 그래서 패드 하나는
지점 하나(또는 같은 상태의 지점들)의 "정적 스냅숏"이다.

소멸자가 다시 멈추는 경우(`@deinit` 안의 `suspend`)에는 `keep`이 쓰인다. 패드 안의 호출 지점은 `keep`으로 표에 붙고,
소멸 루틴 사슬은 패드 대신 `PcCancelPad.keep`(`src/bytecode.zig:880`)을 받아 끝까지 돈다(`project_coroutines.md`
"`@deinit` 안의 취소", 코드 판독).

#### 예제로 보기: 멈춘 자리마다 다른 패드

같은 함수를 0 ~ 3번 재개한 뒤 취소한다. 멈춘 pc마다 `cancel_table`이 어느 패드를 고르는지를 출력과 덤프로 맞춘다.

```cy
-- x04_cancel.cy
type Res:
    id int

fn (&Res) @deinit():
    print('drop %{self.id}')

fn work():
    a := Res{id: 1}
    suspend
    b := Res{id: 2}
    suspend
    print(a.id + b.id)

fn run(steps int):
    print('resume %{steps}, cancel')
    f := fiber work()
    for 0..steps:
        _ = f.resume()
    _ = f.cancel()

run(0)
run(1)
run(2)
run(3)
```

```
resume 0, cancel
resume 1, cancel
drop 1
resume 2, cancel
drop 2
drop 1
resume 3, cancel
3
drop 2
drop 1
exit=0
```

```
--1 `fn work`
0:317 .chk_stk: ret=0, frame=20
0:320 .const_16s: %4 = 1                      # a
0:323 .suspend_op:
0:324 .const_16s: %5 = 2                      # b
0:327 .suspend_op:
0:328 .add_ovf: %6 = %4 + %5 i64
...
0:361 .addr: %10 = &%5                        # 본문의 정상 정리: b, a
0:364 .call: core.@destruct(%10..%11) 9
0:369 .addr: %10 = &%4
0:372 .call: core.@destruct(%10..%11) 9
0:377 .ret_0:
0:378 .addr: %7 = &%4                         # 패드 A: a만
0:381 .mov: %12 = %7
0:384 .call: core.@destruct(%12..%13) 9
0:389 .ret_0:
0:390 .addr: %7 = &%5                         # 패드 B: b, a
0:393 .mov: %18 = %7
0:396 .call: core.@destruct(%18..%19) 9
0:401 .addr: %7 = &%4
0:404 .mov: %18 = %7
0:407 .call: core.@destruct(%18..%19) 9
0:412 .ret_0:
0:413 .jump: jmp @390                         # 패드 C: 인라인된 print 안의 지점들
0:415 .addr: %7 = &%4                         # 패드 D: b의 소멸 호출 중. a만 남았다
0:418 .mov: %15 = %7
0:421 .call: core.@destruct(%15..%16) 9
0:426 .ret_0:
0:427 .ret_0:                                 # 패드 E: a의 소멸 호출 중. 남은 것이 없다
```

| `resume` 횟수 | `Fiber.pc` | 살아 있는 지역 변수 | 하는 일 |
|---|---|---|---|
| 0 | 시작 전 | 없음 | `unwindFiber`가 돌릴 프레임이 없다. 본문도 패드도 돌지 않는다 |
| 1 | 324 | `a` | 패드 A: `drop 1` |
| 2 | 328 | `a`, `b` | 패드 B: `drop 2`, `drop 1` |
| 3 | 끝남 | 없음 | 본문이 끝나며 정상 정리가 돌았다. `cancel()`은 할 일이 없다 |

- 표의 키는 `suspend_op`의 pc(323, 327)가 아니라 다음 명령의 pc다. `SUSPEND`가 `Fiber.pc = pc + 1`로 저장하기 때문이다.
  런타임은 값을 하나도 검사하지 않고 "a가 초기화됐는가"를 안다. 그 답이 pc에 들어 있다.
- 정상 경로에는 이 다섯 패드를 위한 명령이 없다. 실행 중 플래그를 두는 방식(Rust의 drop flag처럼 조건부로 초기화된 지역
  변수에 쓰는 것)과 비교하면, 비용이 실행 시간에서 코드 크기로 옮겨 갔다. `work`는 본문이 61유닛, 패드가 50유닛이다.
- 소멸 순서는 정상 종료와 취소가 같다(선언의 역순). panic은 이 표를 읽지 않으므로 어느 `drop`도 찍히지 않는다. 두 경우를
  견주는 예는 05장 4.8절의 `x05_panic_drop.cy`에 있다.

### 4.10 스택 이동과 pointer layout

borrow(`&x`)와 `[&]T`는 스택 주소다. VM 스택은 `Value[]` 하나이고 `growStackAuto`(`src/thread.zig:1412`)가 1.5배로
키운다. 제자리 `resize`가 실패하면 새 배열로 복사하는데(`growStackPrecise`, `:1499`), 그러면 슬롯 안의 스택 주소를 모두
고쳐야 한다. 이 일은 기록과 보정의 두 단계로 나뉜다.

- 기록: 지점마다 `Gen.setSiteLayout`(`src/mir_bc.zig:2291`)이 그 지점의 프레임 포인터 지도를 만든다. 지도에 표시하는
  슬롯은 다음과 같다.
  - 매개변수. `beginFunc`이 한 번 표시한다.
  - 그 지점에 저장소가 살아 있을 수 있고(`live`) 타입이 스택 포인터를 담을 수 있는(`emit.may_hold_stack_ptr`,
    `src/bc_emit.zig:953`) 지역 변수.
  - 호출 프레임에 놓인 인자. 호스트 함수에 자기 레이아웃이 없어서 인자까지 표시한다.
  - 반환 슬롯(`markSiteSlot`). 피호출자가 쓴 borrow가 읽히기 전에 스택이 옮겨질 수 있다.

  슬롯 하나의 표시는 `PtrSlot`(`src/bytecode.zig:1298`, 64비트 packed struct)이다. 태그 있는 option · result · choice
  안의 슬롯은 "몇 슬롯 앞의 태그가 이 집합일 때만 포인터"라는 조건을 최대 두 개 담는다. 그 뒤
  `emit.push_site_ptr_layout`(`src/bc_emit.zig:1399`)이 중복 제거된 레이아웃 id를 `ptr_table`에 남긴다.

  기록하는 지점은 호출(다섯 종류 모두와 extern 함수 포인터 호출), `gen_next` · `gen_end`, `suspend` 다음, `await`, 함수
  진입, 패드 시작이다.
- 보정: `growStackPrecise`가 프레임을 거슬러 올라가며 각 프레임의 지점 pc로 레이아웃을 찾아
  `patch_frame_ptrs`(`src/thread.zig:165`)를 부른다. 표시된 슬롯이라도 값이 옛 스택 범위 안일 때만 고친다(`patch_addr`,
  `:194`). 표시는 "포인터일 수 있음"이라는 뜻이고, 범위 검사가 마지막 판정이다.

Go의 `copystack`도 같은 두 단계다. 프레임마다 컴파일러가 남긴 pointer bitmap(stack map)을 읽고(`adjustframe`), 표시된
슬롯의 값이 옛 스택 범위 `[old.lo, old.hi)` 안일 때만 delta를 더한다(`adjustpointer`, `runtime/stack.go`).

0.5.10에서는 지도의 정밀도가 Go와 달랐다. Go의 stack map은 safepoint별 liveness를 반영하는데, Cyber는 `reg_end` 아래의
모든 슬롯을 타입만으로 표시했다. MIR 경로는 그 차이를 반쯤 좁혔다. 표시가 지점별 저장소 활성(may-live)을 따르므로 끝난
지역 변수의 슬롯은 빠진다. 다만 이것은 값 활성이 아니라 저장소 활성이다. 또 슬롯을 나눠 쓰는 지역 변수들이 side
code에서는 둘 다 표시될 수 있다. side code는 그 값을 읽지 않고, 범위 검사가 남는다(`setSiteLayout` 주석).

포인터 표시 슬롯에 든 정수가 우연히 옛 스택 범위의 값이면 잘못 고쳐질 수 있다는 점은 같다. 표시는 포인터 타입 슬롯에만
붙으므로 그런 경우는 "설정하지 않은 포인터 필드"나 "조건이 넘쳐 빠진 태그 검사" 정도다(코드 판독, 재현하지 않음).

이 장치에서는 빠뜨린 자리가 여러 번 나왔다. 0.4.4(`c94f1569`, F-10)에서는 main 프레임과 `call_ptr` · `call_union` ·
`call_trait` 지점이 빠져 있던 것을 고쳤다. 0.4.13(F-156 ~ F-159)에서는 wasm32의 4바이트 포인터, choice의 뒤 case에 든
벡터 payload의 둘째 원소부터, 패드 시작의 레이아웃, 레지스터의 절반마다 다른 case를
채웠다(`project_stack_ptr_patch.md`).

MIR 이주 중에도 스택 주소와 프레임 배치의 결함이 나왔다. MIR이 만든 결함은 아니다. 아래 여섯은 트리 경로에도 똑같이
있었고, 모두 0.5.12 ~ 0.5.13에 닫혔다(등록부 6절).

- 스택 값을 빌린 trait 객체의 수신자(N-86)
- `cunion`의 case에 든 스택 주소(N-89)
- `[..N]T`의 원소에 든 borrow(N-95)
- generator를 돌려주는 일반 함수의 반환 슬롯 크기(N-97. 스택 이동이 아니라 호출 규약의 결함이다)
- 시작 전 fiber의 뿌리 프레임(N-100)
- extern 콜백 안에서 스택이 자랄 때 호스트 호출 뒤의 `stack` · fp(N-77)

6.6절이 F-10의 회귀 테스트와 같은 프로그램을 돌린다.

### 4.11 inline

인라인은 낮추기가 한다. `lowerCall`(`src/mir_lower.zig:1435`)은 callee가 `inline_policy.can_inline`을 통과하고 지점이
`inlineCost`(`:1515`)를 통과하면, `call` terminator를 내는 대신 callee의 트리 IR 본문을 그 자리에서
낮춘다(`lowerInline`, `:1588`). 조건은 0.5.10과 같은 수치를 쓴다(`src/inline_policy.zig:26-39`).

- 함수 조건(`can_inline`, `:58`): 사용자 함수이고 generator나 extern이 아니다. `-> never`가 아니고, 본문이 그런 호출로
  끝나지도 않는다. 매개변수는 8개 이하이고, 허용된 문장과 식만 쓰며, IR 노드는 40개 이하다(`#[inline]`이면 120). 결과와
  노드 수는 함수에 캐시한다.
- 지점 조건(`inlineCost`): 다음을 모두 만족해야 한다.
  - 오류 경로가 아니고(`cold_depth == 0`) 패드 안이 아니다.
  - 지금 살아 있는 지역 변수와 임시, callee 매개변수의 슬롯 합이 160 미만이다(`inline_max_reg_end`). 0.5.10은
    `reg_end < 160`으로 쟀고, 배정이 뒤에 도는 지금은 `regEstimate`로 추정한다.
  - 본문이 16노드를 넘으면 루프 안 지점, 루프에서 불리는 함수(`bc_hot`, `sema_call.markHotCall`) 안의 지점, `#[inline]`,
    자기 호출 가운데 하나여야 한다.
  - 중첩 깊이는 3까지, 바깥 인라인 하나 아래의 누적은 160노드까지다.
  - 같은 함수에 다시 들어가지 않는다. 그래서 재귀는 한 단계만 펼친다.
  - cancel 사슬이 섞이지 않는다(`inlineKeepsCancel`, `:1572`). 프레임의 모든 부분이 소멸 루틴이거나 모두 아니어야 한다.
    예외는 둘이다. 소멸 루틴 안에는 builtin 청크의 함수와 선언(`decl`)이 없는 함수도 펼친다. 그 밖의 본문에는 스크립트
    코드를 돌리지 않는 소멸 루틴도 펼친다.

`lowerInline`은 인자를 호출처럼 왼쪽부터 평가해 매개변수마다 새 MIR 지역 변수(`user`)에 넣는다. callee의 `set_ret`은
임시에 쓰게 하고, `ret`은 본문 뒤 블록으로 가는 `goto`로 바꾼다. 본문의 문장은 새 inline site 번호를 달고 나온다.

0.5.10이 여기서 하던 특수 처리 둘은 일반 장치로 바뀌었다. 매개변수 임시로의 복사는 합치기가 없앤다(4.3절). `&지역`
인자를 매개변수에 직접 묶던 `bc_param_pinned`는 `forwardAddrs`가 대신한다. 그래서 인라인된 `self.x`가 `addr` + `load`
없이 레지스터 읽기가 된다(6.8절의 `sum(&q)`).

스택 트레이스는 인라인해도 바뀌지 않는다. 생성기가 다음 세 가지를 남기기 때문이다.

- site마다 `funcs_debug`에 callee 항목을 더한다(`Gen.initSites`, `src/mir_bc.zig:473`).
- 본문의 디버그 심볼을 callee 프레임과 callee 소스 위치로 기록한다(`Chunk.mir_inline`, `pushFailableDebugSym`
  `src/chunk.zig:964`).
- `ByteCodeBuffer.inline_sites`에 `{start, end, call_loc, caller_frame, parent}`를 남긴다.

MIR에서는 한 site의 블록들이 배치에서 흩어질 수 있다. 패드가 본문 뒤로 가기 때문이다. 그래서 조각마다 항목을 하나씩
만들고, 항목끼리는 site처럼 중첩된다(`Gen.open` 주석, `enterSite` `:506`).

`allocStackTrace`(`src/debug.zig:745`)는 VM 프레임의 pc가 인라인 구간 안이면 `getInlineSite`(`:780`)로 가장 안쪽 구간을
찾고, 부모 사슬을 따라 프레임을 펼친다. 6.7절에서 `idiv`가 main에 들어 있어도 트레이스는 `div` · `outer` · `main` 세
프레임이다.

이번 판에서는 같은 커밋을 `-Dno-inline=true`로 빌드해 인라인의 몫을 쟀다. ReleaseSafe, macOS aarch64에서
`src/test/bench`의 벤치를 돌렸고, 값은 hyperfine 5회의 중앙값이다. 기계를 같이 쓰는 중이라 벽시계 시간은 대략값이고,
실행 명령어 수(retired instructions)가 안정된 지표다. 프로세스 전체를 잰 값이므로 약 10 ms의 시작 · 컴파일이 들어 있다.

| 벤치 | 0.5.10 | 0.5.13 | 0.5.13 `-Dno-inline` | 인라인의 몫(0.5.13) |
|---|---|---|---|---|
| `for/for.cy` | 455.4M, 41.8 ms | 450.8M, 39.2 ms | 627.4M, 56.7 ms | 명령어 −28% |
| `fib/fib.cy` | 359.8M, 33.4 ms | 362.4M, 34.4 ms | 411.1M, 37.9 ms | −12% |
| `heap/heap.cy` | 339.1M, 32.0 ms | 330.3M, 30.8 ms | 428.5M, 39.8 ms | −23% |

코드 크기는 덤프의 명령 줄 수로 견주었다. `cyber compile examples/fmt.cy`는 인라인을 끄면 21,886, 켜면 24,753(+13%)이고,
`examples/port_scanner.cy`는 24,894에서 28,480(+14%)으로 는다. 결정 문서가 적은 0.4.3의 수치보다 작다. 그때는 호출 지점
규칙 없이 +133%, 규칙 A · B · C로 +27%였다(`project_bc_inline.md`).

0.5.10 대 0.5.13의 명령어 수는 이 세 벤치에서 ±3% 안이다. 벽시계 시간은 `for`가 약 −6%, `heap`이 약 −4%, `fib`이 약
+3%다. 둘 다 프로세스 전체의 값이다. MIR 결정 문서는 트리 경로 대비 본문 시간을 "for −9%, heap −10%"로
적는다(`project_mid_ir.md` "기본 전환"). 이것은 시작 비용을 뺀 본문만의 값이라 이 표와 직접 비교되지 않는다.

#### 예제로 보기: 같은 함수가 지점에 따라 호출로도, 본문으로도 남는다

`inlineCost`가 가르는 세 경우(작은 본문, 루프 안 지점, `#[inline]`)를 한 프로그램에서 본다. `sumsq`와 `sumsq2`는 속성만
다르다.

```cy
-- x04_inline.cy
fn tiny(x int) -> int:
    return x * 3 + 1

fn sumsq(n int) -> int:
    s := 0
    for 0..n |i|:
        s += i * i + n
    return s

#[inline]
fn sumsq2(n int) -> int:
    s := 0
    for 0..n |i|:
        s += i * i + n
    return s

fn cold(n int) -> int:
    return tiny(n) + sumsq(n) + sumsq2(n)

fn hot(n int) -> int:
    t := 0
    for 0..n |k|:
        t += sumsq(k)
    return t

print(cold(4))
print(hot(4))
```

```
73
20
exit=0
```

`cold`는 전부, `hot`은 안쪽 루프까지 실었다.

```
--3 `fn cold`
0:398 .chk_stk: ret=1, frame=14
0:401 .const_16s: %9 = 3                      # tiny: 본문이 16노드 이하라 어디서나 펼친다
0:404 .mul_ovf: %8 = %5 * %9 i64
0:409 .add_i16_ovf: %7 = %8 + 1 i64
0:414 .mov: %13 = %5
0:417 .call: %8 = x04_inline.sumsq(%13..%14) 1   # 루프 밖 지점이고 속성이 없다: 호출
0:422 .add_ovf: %6 = %7 + %8 i64
0:427 .const_16s: %9 = 0                      # sumsq2: #[inline]이라 같은 본문을 펼친다
0:430 .const_16s: %10 = 0
0:433 .lt: %11 = %10 < %5
0:437 .jump_f: if (!%11) jmp @461
0:440 .mul_ovf: %13 = %10 * %10 i64
0:445 .add_ovf: %12 = %13 + %5 i64
0:450 .add_ovf: %9 = %9 + %12 i64
0:455 .add_i16: %10 = %10 + 1
0:459 .jump: jmp @433
0:461 .add_ovf: %0 = %6 + %9 i64
0:466 .ret:
0:467 .ret:
--4 `fn hot`
0:471 .chk_stk: ret=1, frame=15
0:474 .const_16s: %6 = 0
0:477 .const_16s: %7 = 0
0:480 .lt: %8 = %7 < %5                       # 바깥 루프
0:484 .jump_f: if (!%8) jmp @535
0:487 .mov: %10 = %7                          # sumsq의 매개변수 n
0:490 .const_16s: %9 = 0
0:493 .const_16s: %11 = 0
0:496 .lt: %12 = %11 < %10                    # 안쪽 루프: 속성 없는 sumsq가 펼쳐졌다
0:500 .jump_f: if (!%12) jmp @524
0:503 .mul_ovf: %14 = %11 * %11 i64
0:508 .add_ovf: %13 = %14 + %10 i64
0:513 .add_ovf: %9 = %9 + %13 i64
0:518 .add_i16: %11 = %11 + 1
0:522 .jump: jmp @496
0:524 .add_ovf: %6 = %6 + %9 i64
```

| 지점 | 본문 크기 | 루프 안 | 속성 | 결과 |
|---|---|---|---|---|
| `cold`의 `tiny(n)` | 16노드 이하 | 아니오 | 없음 | 인라인 |
| `cold`의 `sumsq(n)` | 16노드 초과 | 아니오 | 없음 | `call` |
| `cold`의 `sumsq2(n)` | 16노드 초과 | 아니오 | `#[inline]` | 인라인 |
| `hot`의 `sumsq(k)` | 16노드 초과 | 예 | 없음 | 인라인 |

- 인라인 여부는 함수가 아니라 지점의 성질이다. 그래서 `sumsq`는 `cold`에서 `call`이고 `hot`에서 본문이며, 독립된
  `fn sumsq`의 코드도 따로 남는다(발췌에서는 뺐다).
- `cold`의 끝에는 `ret`이 하나 더 있다. 남은 `call` 지점의 빈 cancel pad다. `hot`에는 호출 지점이 없어 패드도 없다.
  인라인은 호출 명령만이 아니라 취소 지점까지 없앤다.
- 루프 카운터는 `add_i16`이고 `s += ...`는 `add_ovf`다. range `for`의 카운터는 MIR의 `wadd`라서 검사가 없다(4.6절). 끝
  값이 `int`이고 카운터가 그보다 작을 때만 1을 더하므로 넘칠 수 없다.
- 인라인 여부는 관찰 가능한 의미를 바꾸지 않지만 fuel 소비는 바꾼다. 펼쳐진 지점은 `call`의 검사점을 잃는다. 05장
  4.9절의 `x05_host_fuel.c`가 그 수를 센다.

### 4.12 명령 집합: 0.4.2의 132개에서 0.5.13의 145개로

`bytecode.zig`의 단위 테스트가 개수를 고정한다(`src/bytecode.zig:1277`, 145). 0.4.2(`b40531a1`) 대비 차이는 아래 표와
같다. 두 판에서 `OpCode` enum을 비교해 실행으로 확인했다. 0.5.10 판은 두 커밋의 enum을 비교했고, 이번 판은 `c2e4dbd0`과
`adade453`의 enum을 비교했다.

| 변화 | 명령 | 커밋 · 릴리스 | 근거 |
|---|---|---|---|
| 삭제 | `enter_jit` | `b4145397`, 0.4.3 | JIT 잔재 삭제(F-61) |
| 추가 | `and_64` | `132d5504`, 0.4.3 | `Array.cap()` 마스크를 const + and 두 dispatch에서 하나로 |
| 추가 | `asr` | `c1485c82`, 0.4.5 | `Int.asr`를 VM에서, 폭 인자로 부호 확장(F-83) |
| 추가 | `fiber_resume`, `suspend_op`, `fiber_end` | `f380f08e`, 0.4.7 | stackful fiber |
| 추가 | `u2f`, `u2f32` | `ec426a11`, 0.4.9 | `r64` ↔ float를 부호 없는 값으로 |
| 추가 | `add_ovf`, `sub_ovf`, `mul_ovf`, `add_i16_ovf`, `neg_ovf` | `b38209a3`, 0.5.0 | 부호 있는 정수 overflow panic |
| 추가 | `chk_err_set` | `24dfa159`, 0.5.7 | `#[bind]` 함수의 error set 검사. 0.5.11에 값을 거친 호출용 모드 추가 |
| 추가 | `global_addr` | 0.5.11 | 관리 타입 전역 변수의 주소. spawn 스레드에서 panic(`project_spawn_globals.md`) |

MIR 도입(0.5.12)과 트리 경로 삭제(0.5.13)는 명령 집합을 바꾸지 않았다. VM은 그대로이고, 생성기가 같은 명령을 다른 순서와
다른 슬롯으로 낼 뿐이다(`project_mid_ir.md` 결정 항목 5).

명령 길이는 1유닛(`ret_0`, `ret`, `end`, `suspend_op`, `fiber_end`, `trap`, `trap_debug`)부터 `closure`의
7+n유닛까지다(`getInstLenAt`, `:903`). VM의 각 `CASE`는 `pc += N`을 하드코딩하므로 두 곳이 어긋나면 안 된다. 푸시 때
인자 수를 검사하는 것은 Trace 빌드뿐이다.

opcode 번호는 `src/vm.h`의 C enum에서 오고 `jumpTable`(computed goto)은 위치로 인덱싱된다.
`STATIC_ASSERT`(`src/vm.c:645`)는 개수만 검사한다. 그래서 enum과 `JENTRY`를 같은 위치에 넣는 것이 규칙이다.

stackful fiber 명령은 스택 자체를 바꾼다. `FIBER_RESUME`(`src/vm.c:1568`)은 호출자의 pc · fp · 스택 범위를 fiber에
저장하고 `t->c.stack_ptr`을 fiber의 스택으로 바꾼다. `SUSPEND`(`:1609`)는 `Fiber.pc = pc + 1`로 두고 호출자의 스택으로
되돌린다. 호스트 호출 너머(`host_depth`가 다를 때)에서는 'Cannot suspend across a host call.' panic이다(`:1618`). C
프레임은 멈출 수 없기 때문이다.

stackless generator 명령은 프레임을 힙과 소비자 스택 사이에서 복사한다.

- `RET_GEN`(`:1460`)은 첫 호출에서 `Generator`를 만들고 돌아간다.
- `GEN_NEXT`(`:1500`)는 힙 프레임을 소비자 스택의 `base + 4`로 `memcpy`하고 `resume_pc`로 뛴다. 이때 `CHK_STK`를
  건너뛰므로 스택 여유를 직접 검사한다.
- `RET_Y`(`:1478`)는 프레임을 힙으로 되돌려 쓴다.

generator의 힙 프레임 크기는 `ret_gen`의 피연산자이고, 본문을 다 낸 뒤 `max_regs`로 패치된다(4.2절). 이 패치가 없던
시절에는 `yield`를 넘는 지역 변수가 잘렸다(0.4.3에서 고침, `project_coroutines.md` "제너레이터 프레임 보존 수정").

### 4.13 부가 표

| 표 | 내용 | 채우는 곳 | 쓰는 곳 |
|---|---|---|---|
| `debugTable` | `DebugSym{pc, loc, frameLoc, file}` 16바이트, pc 순 | `pushFailableDebugSym`(`src/chunk.zig:964`). 실패할 수 있는 명령(`pushFCode*`)만, Trace 빌드는 전부 | panic의 pc → 소스 |
| `funcs_debug` | 함수 · 이름 · 소스 청크 | `emit.pushProc`, 인라인 site마다(`Gen.initSites`) | `frameLoc` 인덱스 |
| `func_table` | 각 함수 `chk_stk`의 pc | `emit.beginFunc` | pc → `ret_size` · 프레임 크기(`get_pc_func_metadata`, `src/debug.zig:46`) |
| `ptr_table`, `ptr_layouts` | 지점 pc → 포인터 레이아웃 id | `Gen.setSiteLayout` + `emit.push_site_ptr_layout` | 스택 이동 보정(4.10절) |
| `cancel_table` | 지점 pc → 패드 pc 또는 `keep` | `Gen.genBody` 끝 | fiber 취소(4.9절) |
| `inline_sites` | 인라인 구간(조각마다)과 부모 | `Gen.enterSite` | 트레이스 펼치기(4.11절) |
| `markers` | pc → 함수 | `emit.beginFunc` | 덤프의 `--N` 줄 |

이 백엔드의 설계 원리는 정상 경로의 비용과 이 표들의 관계에 있다. 표는 모두 pc로 찾고, 호출 명령의 pc가 공통 키이며,
정상 실행은 표를 읽지 않는다. 호출 명령의 pc를 복원할 수 있는 것은 callinfo의 `call_inst_off` 덕분이다.

프레임 한도 때문에 한 함수를 다른 정책으로 다시 낼 때는 이 표들을 함께 되돌려야 한다. `Snapshot`(`src/mir_bc.zig:134`)이
되돌리는 필드 열셋의 목록이 곧 "함수 하나의 생성이 건드리는 상태"의 목록이다. 다만 `markers`와 `ptr_layouts`는 되돌리지
않는다. 다음 시도가 같은 값으로 다시 쓰거나 찾아 쓰기만 하기 때문이다(`Snapshot` 주석).

## 5. 소스 읽기 지도

1. `src/bytecode.zig:1088` `OpCode`와 4.12절 표를 나란히 본다. 길이는 `:903` `getInstLenAt`, 덤프는 `:223`
   `write_inst`에 있다.
2. `src/vm.c`의 `CASE`가 의미의 정답이다: `CHK_STK` `:971`, `CALL` `:986`, `CALL_HOST` `:998`, `RET*` `:1066-1084`,
   `JUMP_F` `:908`, `JUMP` `:924`, `Release` `:945`, `IDIV` `:1804`, `AddOvf` `:1867`, `AddI16Ovf` `:1876`, `GEN_NEXT`
   `:1500`, `FIBER_RESUME` `:1568`, `SUSPEND` `:1609`, `CHK_ERR_SET` `:2014`, `GLOBAL_ADDR` `:2029`. 매크로 `CHECKPOINT`
   `:393`, `INT_OVF_BINOP` `:341`.
3. 드라이버: `src/codegen.zig:15` `genAll` → `:42` `genChunkInner` → `src/mir_bc.zig:32` `genFuncBlock` · `:96`
   `genMainBlock`.
4. MIR 모델: `src/mir.zig`를 위에서부터 읽는다. `Place` · `Operand` · `Rvalue` · `Stmt` · `Terminator`, `:399` `Block`,
   `:427` `Body`, `:659` `layout`, `:789` `write`(덤프 출력기), `:1118` `verify`. 실제 본문은 Trace 빌드에서
   `CYBER_MIR_DUMP=<함수 이름> cyber x.cy`로 본다.
5. 낮추기: `src/mir_lower.zig:47` `lowerFuncBlock`, `:168` `Lowerer`, `:282` `lowerStmt`의 `switch`, `:507` `lowerIf`,
   `:608` `lowerLoop`, `:727` `lowerInto`(식을 자리에 낮춘다), `:893` `lowerOperand`, `:961` `lowerRvalue`, `:1915`
   `lowerArgs`, `:1952` `lowerPlace`.
6. 배정: `src/mir_bc.zig:650` `assignRegs`(may-live `:697`, 합치기 `:840`, linear scan `:895`), `:1065`
   `wantFrameSlots`, `src/mir_coalesce.zig`의 머리 주석과 `:512` `coalesce`, `src/mir_opt.zig:52` `forwardAddrs`. 프레임
   앞부분은 `src/bc_emit.zig:687` `reserveFuncSlots`.
7. 방출: `src/mir_bc.zig:566` `genBody`, `:1397` `locate`, `:1631` `genAssign`, `:1899` `genBinop`, `:2001`
   `genCompare`, `:2053` `genTerm`. 인코딩은 `src/bc_emit.zig`(`:1025` `push_mov`, `:1330` `genConstInt`, `:590`
   `ovfBits`).
8. 호출: `src/mir_lower.zig:1435` `lowerCall`, `src/mir_bc.zig:2179` `genCall`, `:1184` `frameShape`, `:1202`
   `frameStart`, `src/bc_emit.zig:1361` `pushCall`, `:507` `push_chk_err_set`.
9. 인라인: `src/inline_policy.zig:26-39` 한도, `:58` `can_inline`, `src/mir_lower.zig:1515` `inlineCost`, `:1588`
   `lowerInline`, `src/mir_bc.zig:473` `initSites` · `:506` `enterSite`.
10. 해제와 취소: `src/mir_lower.zig:1779` `lowerCancel`, `:1890` `lowerSideCode`, `src/mir_bc.zig:2264` `genDrop`,
    `:2291` `setSiteLayout`, `src/bc_emit.zig:1399` `push_site_ptr_layout`.
11. 점프: `src/chunk.zig:766-801`, `src/mir_bc.zig:2346` `jumpTo`. 소비자: `src/thread.zig:165` `patch_frame_ptrs`,
    `:655` `unwindFiber`, `:1499` `growStackPrecise`, `src/debug.zig:745` `allocStackTrace`.

새 opcode를 넣을 때는 다음 파일을 건드린다.

- `src/vm.h`: enum(위치 주의)
- `src/vm.c`: `JENTRY` 같은 위치 + `CASE`
- `src/bytecode.zig`: enum, `getInstLenAt`, `write_inst`, 개수 테스트
- `src/bc_emit.zig`: push 함수
- `src/mir_bc.zig`: 내는 자리

MIR에 새 연산이 필요하면 `src/mir.zig`(모델과 출력기 · 검증기)와 `src/mir_lower.zig`가 더해진다. `and_64`(`132d5504`)가
opcode만 더한 최소 사례이고, `global_addr`(0.5.11)가 MIR `Rvalue`까지 걸친 사례다.

## 6. 실험

예제는 `$EX/`(이 판의 작업 디렉터리 `ex/04/`)에 있다. 실행은 `cyber x.cy`로 하고, 덤프는 `cyber compile x.cy`의 출력을
`--chunk1`(core) 앞까지 자른 것이다. 덤프에서 경로, `nop32` 헤더 줄, 반복되는 보조 함수(`print[int]` 등)는 지웠다.
`...`는 생략한 곳이고 `#` 뒤는 덧붙인 주석이다.

모든 예제를 0.5.13 바이너리(macOS aarch64)로 돌렸고, 비교가 있는 곳은 0.5.10 바이너리로도 돌렸다. 프로그램의 출력은 모든
예제에서 두 버전이 같고, 달라진 것은 덤프다. 0.5.12 릴리스 노트가 적은 대로 `cyber compile`의 출력 모양(슬롯 번호, 명령
순서, 패드 위치)은 버전 사이의 호환 대상이 아니다.

덤프의 청크 0은 이제 `@program_init`(전역 변수 초기화)과 `@program_deinit`(전역 변수 소멸, `core.@deinit` 호출)으로
시작하고 그 뒤에 `--start`가 온다. 아래에서는 모든 덤프에 똑같이 나오는 main의 첫머리와 끝을 생략한다.

- 첫머리는 `const_64 %1 = <주소>`, `const_64` 넷, `store_4w`다. core의 전역 변수 `Wyhash.secret [4]int`의 초기화가
  `@program_init`을 거쳐 main에 인라인된 것이다.
- 끝은 `nops 'program end.'`, `call core.@deinit`, `end`다.

### 6.1 산술, 상수 접기, 복사 합치기

```cy
fn calc(a int, b int, c int) -> int:
    return a * b + c - 3

fn bump(x int) -> int:
    y := x + 1
    return y * 2

n := calc(4, 5, 6)
m := 2 + 3 * 4
print(n + m)
print(bump(n))
```

출력(실행 확인): `37`, `48`.

```
--start
0:88  .const_16s: %2 = 4                      # calc(4, 5, 6)이 main에 인라인: 매개변수 a, b, c
0:91  .const_16s: %3 = 5
0:94  .const_16s: %4 = 6
0:97  .mul_ovf: %6 = %2 * %3 i64
0:102 .add_ovf: %5 = %6 + %4 i64
0:107 .const_16s: %7 = 3
0:110 .sub_ovf: %1 = %5 - %7 i64              # 결과가 곧장 n(%1)에
0:115 .const_16s: %2 = 14                     # m := 2 + 3 * 4 는 sema가 접었다. a의 슬롯 %2를 다시 쓴다
0:118 .add_ovf: %3 = %1 + %2 i64
0:123 .mov: %15 = %3                          # print → to_print_string → int_fmt 인라인 세 단계의 인자: mov 하나
0:126 .const_16: %16 = 2
0:129 .call_host: %8 = int_fmt(%15..%17)
0:134 .call_host: %4 = prints_(%8..%9)        # int_fmt의 결과 %8..%10이 그대로 prints_의 인자
0:139 .const_str: %8..%11 = '\n' ascii=true
0:146 .call_host: %4 = prints_(%8..%9)
0:151 .add_i16_ovf: %4 = %1 + 1 i64           # bump(n) 인라인: x는 n과 합쳐져 %1을 직접 읽는다
0:156 .const_16s: %5 = 2
0:159 .mul_ovf: %3 = %4 * %5 i64
...
--0 `fn calc`
0:206 .chk_stk: ret=1, frame=11
0:209 .mul_ovf: %9 = %5 * %6 i64
0:214 .add_ovf: %8 = %9 + %7 i64
0:219 .const_16s: %10 = 3
0:222 .sub_ovf: %0 = %8 - %10 i64
0:227 .ret:
--1 `fn bump`
0:231 .chk_stk: ret=1, frame=8
0:234 .add_i16_ovf: %6 = %5 + 1 i64
0:239 .const_16s: %7 = 2
0:242 .mul_ovf: %0 = %6 * %7 i64
0:247 .ret:
```

읽을 것.

- 4.1절의 MIR 덤프와 `fn calc`를 나란히 놓으면 대응이 보인다. `_1.._3`(매개변수)이 `%5..%7`, 임시 `_5` · `_4`가 `%9` ·
  `%8`, `_0`이 `%0`이다. 상수 3은 레지스터에 있어야 해서 scratch `%10`에 놓인다. 프레임 크기 11은 그 scratch까지 센
  값이다.
- 0.5.10의 같은 자리(`print(n + m)`)는
  `mov %4 = %3; mov %12 = %4; mov %20 = %12; const_64 %21 = 2; call_host %13 = int_fmt; mov_3 %9 = %13; call_host prints_`였다.
  인라인 단계마다 매개변수 임시로 복사했고, `int_fmt`의 3슬롯 결과를 다음 호출의 인자 자리로 옮겼다. 0.5.13은 `mov`
  하나와 호출 둘이다. 앞의 셋 가운데 둘은 합치기가(4.3절), `mov_3`은 호출 슬롯 배치가(4.5절) 없앴다. 포맷 상수 `2`를
  싣는 명령도 6유닛 `const_64`에서 3유닛 `const_16`으로 바뀌었다.
- 청크 0에서 core 앞까지를 세면, 이 예제에서 `mov` 계열 명령 수는 18개에서 6개로, 코드 길이는 422유닛에서 330유닛으로
  줄었다. 6.2절 예제에서는 14 → 6, 438 → 361이다. 다만 두 버전의 `@program_init` 주변 코드가 달라 유닛 수에는 MIR과
  무관한 몫이 섞여 있다.
- 남은 비용도 있다. `x - 3`은 여전히 `const_16s` + `sub_ovf` 두 명령이다(4.6절).

### 6.2 호출, 반환 슬롯, 재귀의 한 단계 펼치기

```cy
fn tri(n int) -> int:
    s := 0
    i := 0
    while i < n:
        s += i
        i += 1
    return s

fn fact(n int) -> int:
    if n <= 1:
        return 1
    return n * fact(n - 1)

x := tri(10)
y := fact(10)
print(x + y)
```

출력(실행 확인): `3628845`.

```
0:88  .const_16s: %6 = 10
0:91  .call: %1 = e2_call.tri(%6..%7) 0       # tri는 루프가 있고 16노드를 넘어 main(루프 밖)에서는 호출로 남는다. x(%1)가 반환 슬롯
0:96  .const_16s: %3 = 10                     # fact(10)은 인라인: n = 10
0:99  .const_16s: %5 = 1
0:102 .le: %4 = %3 <= %5
0:106 .jump_f: if (!%4) jmp @114
0:109 .const_16s: %2 = 1
0:112 .jump: jmp @132
0:114 .const_16s: %10 = 1
0:117 .sub_ovf: %9 = %3 - %10 i64             # n - 1이 곧장 인자 슬롯 %9에
0:122 .call: %4 = e2_call.fact(%9..%10) 1     # 안쪽의 자기 호출은 호출로
0:127 .mul_ovf: %2 = %3 * %4 i64
0:132 .add_ovf: %3 = %1 + %2 i64
...
--0 `fn tri`
0:179 .chk_stk: ret=1, frame=9
0:182 .const_16s: %6 = 0
0:185 .const_16s: %7 = 0
0:188 .lt: %8 = %7 < %5                       # bb1: 루프 머리
0:192 .jump_f: if (!%8) jmp @207
0:195 .add_ovf: %6 = %6 + %7 i64              # bb2
0:200 .add_i16_ovf: %7 = %7 + 1 i64
0:205 .jump: jmp @188                         # back edge: 오프셋이 음수라 CHECKPOINT
0:207 .mov: %0 = %6                           # bb5: _0 = copy _2
0:210 .ret:
--1 `fn fact`
0:214 .chk_stk: ret=1, frame=15
0:217 .const_16s: %7 = 1
0:220 .le: %6 = %5 <= %7
0:224 .jump_f: if (!%6) jmp @231
0:227 .const_16s: %0 = 1
0:230 .ret:
0:231 .const_16s: %8 = 1
0:234 .sub_ovf: %7 = %5 - %8 i64              # 한 단계 펼친 안쪽 본문의 n
0:239 .const_16s: %9 = 1
0:242 .le: %8 = %7 <= %9
0:246 .jump_f: if (!%8) jmp @254
0:249 .const_16s: %6 = 1
0:252 .jump: jmp @272
0:254 .const_16s: %14 = 1
0:257 .sub_ovf: %13 = %7 - %14 i64
0:262 .call: %8 = e2_call.fact(%13..%14) 1
0:267 .mul_ovf: %6 = %7 * %8 i64
0:272 .mul_ovf: %0 = %5 * %6 i64
0:277 .ret:
0:278 .ret:                                   # 빈 cancel pad 하나
```

읽을 것.

- `tri`의 바이트코드는 4.1절 MIR의 블록 배치 그대로다. `bb3` → `bb4` → `bb5`의 빈 `goto`는 명령이 없다. 지역 변수
  `s`(`_2`)와 반환값(`_0`)은 합쳐지지 않았다(`mov %0 = %6`). 반환 슬롯 `%0`은 호출자의 프레임 안에 있어 이 분석의
  "그룹"에 들지 않는다. 0.5.10도 같은 `mov`를 냈다.
- 재귀는 한 단계만 펼쳐진다(4.11절). `fact` 본문 안에 본문이 한 번 들어 있고 그 안의 호출은 `call`이다.
- 호출 `fact(n - 1)`의 인자는 `sub_ovf %13 = …`가 곧장 인자 슬롯에 쓴다. 0.5.10에서도 그랬다. 그때는 인자를 프레임 안
  임시에 계산했기 때문이고, MIR 경로에서는 `wantFrameSlots`가 같은 결과를 낸다.
- `fact`의 마지막 `ret`은 호출 지점의 빈 cancel pad다. 정리할 지역 변수가 없어도 fiber 취소가 프레임을 끝내려면 `ret`이
  필요하다.

### 6.3 overflow 검사 명령과 폭

```cy
fn f64(a int, b int) -> int:
    return a + b

fn f32(a i32, b i32) -> i32:
    return a + b

fn fraw(a r64, b r64) -> r64:
    return a + b

fn dec(a int) -> int:
    return a - 1

print(f64(1, 2))
print(f32(i32(2147483646), i32(1)))
print(fraw(r64(0xFFFFFFFFFFFFFFFF), r64(1)))
print(dec(10))
print(int.max.checked_add(1) ?else -1)
print(int.max.wrapping_add(1))
print(f64(int.max, 1))
```

출력(실행 확인, 종료 코드 1):

```
3
2147483647
0x0
9
-1
-9223372036854775808
panic: Integer overflow.

$EX/e3_ovf.cy:2:12 f64:
    return a + b
           ^
$EX/e3_ovf.cy:19:7 main:
print(f64(int.max, 1))
      ^
```

```
--0 `fn f64`
0:397 .chk_stk: ret=1, frame=7
0:400 .add_ovf: %0 = %5 + %6 i64
0:405 .ret:
--1 `fn f32`
0:412 .add_ovf: %0 = %5 + %6 i32              # 같은 명령, 폭만 다르다
--2 `fn fraw`
0:424 .add: %0 = %5 + %6                      # raw 정수는 감긴다
--3 `fn dec`
0:435 .const_16s: %6 = 1
0:438 .sub_ovf: %0 = %5 - %6 i64              # x - 1에는 즉치형이 없다
```

main 쪽(발췌):

```
0:127 .const_32:                              # i32(2147483646): 피연산자가 찍히지 않는다(6.12절)
0:131 .const_16: %3 = 1
0:134 .add_ovf: %1 = %2 + %3 i32
...
0:241 .const_64: %8 = 9223372036854775807
0:247 .const_16s: %9 = 1
0:250 .call: %2..%4 = Int.checked_add(%8..%10) 11
0:255 .is_zero: %4 = (%2 == 0)                # ?int의 tag
0:258 .jump_t: if (%4) jmp @266
0:261 .mov: %1 = %3                           # payload
0:264 .jump: jmp @272
0:266 .const_64: %1 = 18446744073709551615    # -1: const_16s는 0..32767만 받는다
...
0:300 .const_64: %2 = 9223372036854775807
0:306 .const_16s: %3 = 1
0:309 .add: %1 = %2 + %3                      # wrapping_add가 인라인되어 감기는 add 하나
...
0:341 .const_64: %2 = 9223372036854775807
0:347 .const_16s: %3 = 1
0:350 .add_ovf: %1 = %2 + %3 i64              # 여기서 panic. 트레이스는 f64 프레임을 복원한다
```

읽을 것.

- 검사하는 명령을 쓸지 감기는 명령을 쓸지는 타입이 정한다(4.6절). `i32`의 덧셈은 `add_ovf … i32`이고, VM이 32비트에서
  부호 확장한 뒤 검사한다.
- 마지막 줄의 `f64(int.max, 1)`은 main에 인라인됐지만, 트레이스에는 `f64`와 `main` 두 프레임이 나온다(4.11절).
- `-1`은 6유닛 `const_64`로 나오고 `x - 1`은 두 명령으로 나온다. 둘 다 0.5.10과 같다(8절 7).

### 6.4 프레임을 직접 보기

```cy
use meta

fn g(a int, b int) -> int:
    c := a * 10 + b
    while c < 0:
        c += 1
    meta.dump_frame()
    return c

r := g(3, 4)
print(r)
```

출력(실행 확인. 주소 값은 실행마다 다르다):

```
frame: %0=2563462876032, info=10, ret_pc=bytecode.Inst@254da650d46, ret_fp=value.Value@254da462000
  locals: %5=3, %6=4, %7=34, %8=66560, %9=2563464564188, %10=2563462537224, %11=12297829382473034410,
34
```

```
--0 `fn g`
0:141 .chk_stk: ret=1, frame=12
0:144 .const_16s: %9 = 10
0:147 .mul_ovf: %8 = %5 * %9 i64
0:152 .add_ovf: %7 = %8 + %6 i64
0:157 .const_16s: %9 = 0
0:160 .lt: %8 = %7 < %9
0:164 .jump_f: if (!%8) jmp @174
0:167 .add_i16_ovf: %7 = %7 + 1 i64
0:172 .jump: jmp @157
0:174 .call_host: %8 = dump_frame(%12..%12)
0:179 .mov: %0 = %7
0:182 .ret:
0:183 .ret:
```

읽을 것.

- `%0`(반환 슬롯)은 쓰레기 값이다. `chk_stk`가 이 슬롯을 0으로 채우지 않고(4.5절), `mov %0 = %7`은 아직 실행되지 않았다.
- `info=10`은 `CALL_INST_LEN(5) << 1`이다. 호출 명령의 길이가 callinfo에 들어 있어서, 반환 pc에서 호출 지점의 pc를
  복원할 수 있다.
- `%5=3`과 `%6=4`가 매개변수이고, `%7=34`가 지역 변수 `c`다. `%8`부터는 scratch와 호출 프레임이 쓰던 자리라 뜻 없는
  값이다. `%11`의 `0xAAAA…`는 ReleaseSafe 빌드가 새 스택에 채워 둔 패턴이다.
- 프레임 크기는 12이고, 0.5.10에서도 12였다. `dump_frame` 호출의 프레임은 `liveTop`(c 다음인 `%8`)에서 시작해
  `%8..%11`을 쓴다.

### 6.5 해제 삽입과 cancel pad

```cy
type Res:
    id int

fn (&Res) @deinit():
    print('drop %{self.id}')

fn work(n int) -> int:
    r := Res{id: n}
    s := 'n=%{n}'
    k := s.len()
    return r.id + k

fn heap(n int) -> int:
    p := ^Res{id: n}
    return p.id * 2

print(work(7))
print(heap(8))
```

출력(실행 확인): `drop 7`, `10`, `drop 8`, `16`.

```
--1 `fn work`
0:357 .chk_stk: ret=1, frame=35
0:360 .mov: %6 = %5                           # r := Res{id: n}: r은 %6
0:363 .const_str: %16..%19 = 'n=' ascii=true
0:370 .const_str: %19..%22 = '' ascii=true
0:377 .mov_3: %10 = %16
0:380 .mov_3: %13 = %19
0:383 .mov: %26 = %5
0:386 .const_16: %27 = 2
0:389 .call_host: %19 = int_fmt(%26..%28)
0:394 .mov_3: %16 = %19
0:397 .addr: %19 = &%10
0:400 .mov: %26 = %19
0:403 .const_16s: %27 = 2
0:406 .addr: %20 = &%16
0:409 .mov: %28 = %20
0:412 .const_16s: %29 = 1
0:415 .call_host: %19 = interpolate(%26..%28)
0:420 .mov_3: %7 = %19                        # s는 %7..%9
0:423 .addr: %23 = &%16
0:426 .call: core.@destruct(%23..%24) 8       # 보간 인자 배열의 정리
0:431 .addr: %23 = &%10
0:434 .call: core.@destruct(%23..%24) 7
0:439 .addr: %15 = &%7
0:442 .call_host: %10 = len(%15..%16)
0:447 .add_ovf: %0 = %6 + %10 i64             # r.id는 레지스터 %6에서 직접
0:452 .addr: %11 = &%7
0:455 .dtor_str: destruct [%11]               # s 해제: intrinsic
0:457 .addr: %15 = &%6
0:460 .call: core.@destruct(%15..%16) 10      # r 해제: @destruct[Res]
0:465 .ret:                                   # 여기까지 본문 109유닛
0:466 .addr: %22 = &%10                       # 여기부터 cancel pad 6개, 120유닛
0:469 .mov: %27 = %22
0:472 .call: core.@destruct(%27..%28) 7
0:477 .addr: %22 = &%6
0:480 .mov: %27 = %22
0:483 .call: core.@destruct(%27..%28) 10
0:488 .ret:
...
0:568 .addr: %22 = &%7
0:571 .dtor_str: destruct [%22]
0:573 .addr: %22 = &%6
0:576 .mov: %27 = %22
0:579 .call: core.@destruct(%27..%28) 10
0:584 .ret:
0:585 .ret:                                   # 마지막 지점(r의 소멸 호출)의 빈 패드
--2 `fn heap`
0:589 .chk_stk: ret=1, frame=12
0:592 .new: %7 = Res{size=8}
0:596 .store_64: [%7 + 0] = %5
0:600 .mov: %6 = %7                           # box를 scratch에 만든 뒤 지역 p(%6)로
0:603 .load_64: %7 = [%6 + 0]
0:607 .const_16s: %8 = 2
0:610 .mul_ovf: %0 = %7 * %8 i64
0:615 .release: %6.rc -= 1; jmp 11            # rc가 0이 아니면 소멸자 호출을 건너뛴다
0:618 .mov: %11 = %6
0:621 .call: core.@deinitObject(%11..%12) 12
0:626 .ret:
0:627 .ret:
```

읽을 것.

- 해제는 sema가 정한 자리에 그대로 나온다(4.8절). 꼴은 해제하는 값에 따라 다르다. `str`은 `dtor_str` 한 명령이고, 사용자
  타입은 `@destruct[T]` 호출이며, 힙 박스는 `release`와 조건부 `@deinitObject`다. 4.1절의 `heap` MIR과 맞춰 보면,
  `drop _2 with @deinitObject -> bb2 cancel bb1`이 `release`부터 `call`까지의 세 명령이 되고 `bb1: cancel_return`이
  마지막 `ret`이 된다.
- 패드는 본문 뒤에 모이고, 지점마다 "그때 살아 있던 것"만 정리한다. 첫 패드는 보간 인자 하나와 `r`을 정리하고,
  마지막에서 둘째 패드는 `s`와 `r`을 정리한다. 본문에서 `addr` + `call`인 정리가 패드에서는 `addr` + `mov` +
  `call`이다(4.9절). 패드의 호출 프레임을 본문의 살아 있는 지역 변수 위(`%22` 이후)에 놓기 때문이다.
- 0.5.10에서 같은 함수는 본문 121유닛에 패드 93유닛이었고 프레임은 38이었다. 0.5.13에서는 본문 109유닛에 패드
  120유닛이고 프레임은 35다. 정상 경로는 짧아지고 패드는 길어졌다.
- `new` 뒤의 `mov %6 = %7`은 합쳐지지 않은 복사다. MIR에서는 `_2 = box init Res {copy _1}` 한 문장이고, 생성기가 box를
  scratch에서 끝까지 초기화한 뒤 지역 변수로 옮긴다(`genInitBox`, `src/mir_bc.zig:1785`). MIR의 복사가 아니므로 합치기와
  `forwardLen`(4.3절)의 대상이 아니다. 코드 생성의 상수 배 비효율 가운데 아직 남은 몫이다(S-12, 8절 6).
- `@destruct[Res]`의 덤프에는 `call_host @borrow_push`, `call Res.@deinit`, `call_host @borrow_pop`이 순서대로 있다(실행
  확인. 4.8절).

### 6.6 동적 호출과 스택 이동 보정

```cy
fn rec(n int) -> int:
    if n == 0: return 0
    k := 0
    while k < 1:
        k += 1
    return rec(n - 1) + k

type Fn1 = fn(int) -> int

fn via_ptr(f Fn1, p &int) -> int:
    z := 0
    while z < 1:
        z += 1
    r := f(20000)
    return r + p.* + z

fn via_union(f Func[Fn1], p &int) -> int:
    ...                      # 본문은 via_ptr과 같다

type Deep trait:
    fn go() -> int

type D:
    with Deep
    n int

fn (&D) go() -> int:
    return rec(self.n)

fn via_trait(d &Dyn[Deep], p &int) -> int:
    z := 0
    while z < 1:
        z += 1
    r := d.go()
    return r + p.* + z

x := 42
p := &x
print(rec(20000))
print(p.*)
print(via_ptr(rec, &x))
print(via_union(rec, &x))
d := D{n: 20000}
print(via_trait(&d, &x))
```

출력(실행 확인): `20000`, `42`, `20043`, `20043`, `20043`.

```
--1 `fn via_ptr`
0:427 .chk_stk: ret=1, frame=14
...
0:450 .mov: %12 = %5                          # 함수 포인터를 callee 슬롯(base + 3)에
0:453 .const_16s: %13 = 20000
0:456 .call_ptr: ?..%9 = %12(%13..)           # 2유닛. 결과는 r(%8)에
0:458 .load_64: %10 = [%6 + 0]                # p.*: 스택이 옮겨졌다면 %6은 보정된 주소여야 한다
0:462 .add_ovf: %9 = %8 + %10 i64
0:467 .add_ovf: %0 = %9 + %7 i64
--2 `fn via_union`
0:500 .mov: %12 = %5
0:503 .const_16s: %13 = 20000
0:506 .call_union: ?..%9 = call_union(%13..)
--4 `fn via_trait`
0:570 .mov_2: %13 = %5                        # Dyn[Deep]은 vtable id + 구현체 포인터 2슬롯
0:573 .call_trait: ?..%10 = %13.vtable[0](%14..)
0:576 .load_64: %11 = [%7 + 0]
```

읽을 것.

- `rec(20000)`은 스택을 여러 번 키운다. 그때마다 main의 `p`(`&x`)와 각 `via_*` 프레임의 매개변수 `p`가 보정돼야 한다.
  main 프레임이 보정되지 않고 간접 호출 세 종류의 지점에 포인터 레이아웃이 없던 결함이 F-10이다. 값이 `42`와 `20043`으로
  맞게 나오는 것이 보정이 된 증거다. 같은 프로그램이 `src/test/functions/stack_grow_ptr_patch.cy`로 등록돼 있다(회귀
  시험 확인: `adade453`의 behavior 테스트 전체가 통과한다).
- `rec`의 `while k < 1`은 인라인을 막으려는 장치다. 루프가 있으면 노드 수가 16을 넘는다.
- 덤프의 `?..%9`는 덤프 쪽이 반환 슬롯의 시작을 모른다는 표시다. 동적 호출 명령에는 반환 크기 피연산자가 없다.

### 6.7 인라인된 본문 안의 panic

```cy
fn div(a int, b int) -> int:
    return a / b

fn outer(x int) -> int:
    return div(100, x) + 1

i := 0
s := 0
while i < 3:
    s += outer(2 - i)
    i += 1
print(s)
```

출력(실행 확인, 종료 코드 1):

```
panic: Division by zero.

$EX/e9_trace.cy:2:12 div:
    return a / b
           ^
$EX/e9_trace.cy:5:12 outer:
    return div(100, x) + 1
           ^
$EX/e9_trace.cy:10:10 main:
    s += outer(2 - i)
         ^
```

```
0:88  .const_16s: %1 = 0
0:91  .const_16s: %2 = 0
0:94  .const_16s: %4 = 3
0:97  .lt: %3 = %1 < %4
0:101 .jump_f: if (!%3) jmp @137
0:104 .const_16s: %6 = 2
0:107 .sub_ovf: %5 = %6 - %1 i64              # outer의 x
0:112 .const_16s: %7 = 100
0:115 .idiv: %6 = %7 / %5                     # div의 본문. 여기서 panic
0:120 .add_i16_ovf: %4 = %6 + 1 i64
0:125 .add_ovf: %2 = %2 + %4 i64
0:130 .add_i16_ovf: %1 = %1 + 1 i64
0:135 .jump: jmp @94
```

읽을 것.

- main 프레임 하나에 세 함수의 코드가 들어 있지만 트레이스는 세 프레임이다. `idiv`의 pc가 `div`의 인라인 구간 안이고, 그
  부모가 `outer`의 구간이다(4.11절).
- 루프 본문은 명령 여덟 개다. 0.5.10에는 `x`를 `div`의 매개변수 임시로 옮기는 `mov %8 = %5`가 하나 더 있었다.
- `idiv`는 덤프에 폭을 찍지 않는다. 피연산자 `bits`는 있는데 덤프 쪽이 빠뜨린 것이고, 6.12절과 같은 계통이다.

### 6.8 레지스터 안의 레코드, 1바이트 필드, `&지역` 인자

```cy
type Pt:
    x int
    y int

type Flag:
    on bool
    n int

fn sum(p &Pt) -> int:
    return p.x + p.y

p := Pt{x: 3, y: 4}
p.x = p.x + 10
q := Pt{x: p.y, y: p.x}
f := Flag{on: true, n: 5}
var o ?int = 7
if o |v|:
    print(v + sum(&q))
print(f.on)
```

출력(실행 확인): `24`, `true`.

```
0:88  .const_16s: %1 = 3                      # p는 %1..%2. 필드가 곧 레지스터
0:91  .const_16s: %2 = 4
0:94  .add_i16_ovf: %1 = %1 + 10 i64          # p.x = p.x + 10: 한 명령
0:99  .mov: %3 = %2                           # q.x = p.y
0:102 .mov: %4 = %1                           # q.y = p.x
0:105 .true: %7 = true
0:107 .const_16s: %8 = 5
0:110 .addr: %9 = &%5                         # f는 %5..%6. bool 필드가 있어 메모리 경로
0:113 .memsetz: [%9+1..8] = 0                 # on 뒤의 빈 7바이트를 0으로
0:117 .store_8: [%9 + 0] = %7
0:121 .store_64: [%9 + 8] = %8
0:125 .const_16s: %7 = 1                      # o ?int = 7: tag 1, payload 7
0:128 .const_16s: %8 = 7
0:131 .is_zero: %9 = (%7 == 0)
0:134 .jump_t: if (%9) jmp @178
0:137 .mov: %10 = %8                          # v
0:140 .add_ovf: %12 = %3 + %4 i64             # sum(&q) 인라인: p.x + p.y가 q의 레지스터를 직접 읽는다
0:145 .add_ovf: %11 = %10 + %12 i64
...
0:178 .addr: %10 = &%5
0:181 .load_8: %9 = [%10 + 0]                 # f.on: 1바이트 필드는 주소를 거쳐 읽는다
--0 `fn sum`
0:224 .chk_stk: ret=1, frame=8
0:227 .load_64: %6 = [%5 + 0]                 # 인라인되지 않은 sum은 포인터를 거친다
0:231 .load_64: %7 = [%5 + 8]
0:235 .add_ovf: %0 = %6 + %7 i64
```

읽을 것.

- 8바이트 정렬 필드는 레지스터 그 자체다(4.4절). 그래서 `p.x = p.x + 10`이 `add_i16_ovf` 하나다.
- 인라인된 `sum(&q)`에는 `addr`도 `load_64`도 없다. `&q`를 담는 매개변수 `p`가 한 지역 변수의 주소만 담는 지역
  변수이므로, `forwardAddrs`가 `p.*.x`를 `q.x`로 바꾼다(4.3절). 0.5.10은 `bc_param_pinned`로 같은 결과를 냈다. 따로
  생성된 `fn sum`과 비교하면 차이가 보인다.
- `Flag` 초기화의 `memsetz`는 0.5.10 덤프에 없던 줄이다. 좁은 필드와 다음 필드 사이의 바이트를 정의된 값으로 만든다.
  전에는 이 바이트가 초기화되지 않았다(O-21의 수정, 4.4절).
- `var o ?int = 7`은 0.5.10에서 임시에 만든 뒤 `mov_2`로 옮겼다. 지금은 `%7..%8`에 직접 만든다.
- payload를 `v`로 옮기는 `mov %10 = %8`은 남았다. MIR에서 이 문장은 `_8 = copy _6.@8`, 곧 지역 변수의 한 필드를 읽는
  것이다. 합치기는 지역 변수 전체의 복사만 후보로 삼으므로(4.3절) 필드에서 꺼낸 값은 `mov`가 된다. 같은 덤프에서 `o`를
  숨은 지역 변수 `_opt`로 옮기는 `_6 = copy _5`는 합쳐져 명령이 없다(실행 확인: MIR 덤프와 바이트코드 덤프의 대조).

### 6.9 다중 대입과 평가 순서

```cy
fn say(n int) -> int:
    print('say %{n}')
    return n

a := 0
b := 1
i := 0
while i < 10:
    a, b = b, a + b
    i += 1
print(a)

x := say(1) + say(2) * say(3)
print(x)
p, q := say(4), say(5)
print(p - q)
```

출력(실행 확인): `55`, `say 1`, `say 2`, `say 3`, `7`, `say 4`, `say 5`, `-1`.

```
0:97  .const_16s: %5 = 10
0:100 .lt: %4 = %3 < %5
0:104 .jump_f: if (!%4) jmp @125
0:107 .add_ovf: %5 = %1 + %2 i64              # a + b를 임시에
0:112 .mov: %1 = %2                           # a = b
0:115 .mov: %2 = %5                           # b = 임시
0:118 .add_i16_ovf: %3 = %3 + 1 i64
0:123 .jump: jmp @97
...
0:153 .const_16s: %10 = 1
0:156 .call: %5 = e4_multi.say(%10..%11) 0    # say(1)이 먼저
0:161 .const_16s: %12 = 2
0:164 .call: %7 = e4_multi.say(%12..%13) 0
0:169 .const_16s: %13 = 3
0:172 .call: %8 = e4_multi.say(%13..%14) 0
0:177 .mul_ovf: %6 = %7 * %8 i64
0:182 .add_ovf: %4 = %5 + %6 i64
...
0:215 .const_16s: %10 = 4
0:218 .call: %5 = e4_multi.say(%10..%11) 0    # p, q := say(4), say(5): 결과가 곧장 p(%5), q(%6)
0:223 .const_16s: %11 = 5
0:226 .call: %6 = e4_multi.say(%11..%12) 0
0:231 .sub_ovf: %7 = %5 - %6 i64
```

읽을 것.

- `a, b = b, a + b`는 명령 셋이다. 0.5.10은 넷이었다(`mov %5 = %2; add_ovf %6 = %1 + %2; mov %1 = %5; mov %2 = %6`).
  sema는 여전히 오른쪽 값을 숨은 지역 변수 둘에 먼저 계산한다. MIR은
  `_6 = copy _3; _7 = add copy _2, copy _3; _2 = copy _6; _3 = copy _7`이다(`_2` · `_3`이 `a` · `b`, `_6` · `_7`이 숨은
  지역 변수. 실행 확인: `CYBER_MIR_DUMP=main`). 첫 숨은 지역 변수 `_6`은 `b`의 복사이고, `b`가 다시 쓰이기 전에
  마지막으로 읽힌다. 그래서 `b`와 한 그룹이 되어 `_6 = copy _3`이 사라진다. `_7`에 값을 쓰는 지점에서는 `b`의 옛 값이
  아직 필요하다. 그래서 `_7`은 `b`와 간섭해 따로 슬롯(`%5`)을 받는다. 남는 `mov` 둘과 `add_ovf` 하나가 이 병렬 대입의
  최소다(9절 Q7).
- `p, q := say(4), say(5)`에서 0.5.10은 호출마다 결과를 숨은 임시로 받은 뒤 `mov` 둘을 냈다. 지금은 `mov`가 없다.
- 평가 순서는 `say 1`, `say 2`, `say 3`으로 그대로다. 회귀 테스트는 `src/test/functions/eval_order.cy`와
  `src/test/control_flow/multi_assign.cy`다(회귀 시험 확인).

### 6.10 제너레이터와 fiber

```cy
generator fn count(n int) -> int:
    i := 0
    while i < n:
        yield i
        i += 1

fn steps(name str):
    print('%{name}: first')
    suspend
    print('%{name}: last')

g := count(3)
while g.next() |v|:
    print(v)

f := fiber steps('a')
_ = f.resume()
_ = f.resume()
print(f.status())
```

출력(실행 확인): `0`, `1`, `2`, `a: first`, `a: last`, `FiberStatus.done`.

```
--0 `fn count`
0:307 .chk_stk: ret=2, frame=10
0:310 .ret_gen: ret gen(type=167, %6..%10, resume_off=5, ret_size=2)   # 첫 호출: Generator를 만들고 돌아간다
0:315 .const_16s: %7 = 0                      # 첫 next()가 여기서 재개
0:318 .lt: %8 = %7 < %6
0:322 .jump_f: if (!%8) jmp @342
0:325 .const_16s: %0 = 1                      # ?int의 tag
0:328 .mov: %1 = %7                           # payload
0:331 .ret_y: yield ret=2, resume_off=4, done=false
0:335 .add_i16_ovf: %7 = %7 + 1 i64
0:340 .jump: jmp @318
0:342 .const_16s: %8 = 0                      # 끝: none
0:345 .addr: %9 = &%0
0:348 .memsetz: [%9+8..16] = 0
0:352 .store_64: [%9 + 0] = %8
0:356 .ret_y: yield ret=2, resume_off=4, done=true
--4 `fn Generator[fn(int) -> int].next`
0:728 .chk_stk: ret=2, frame=13
0:731 .gen_next: %7..%9 = next(%6)
0:735 .mov_2: %0 = %7
0:738 .ret_n: ret %0..%2
0:740 .ret_n: ret %0..%2
```

`steps`(프레임 38)의 본문은 0:363 ~ 0:592이고 `suspend_op`는 0:476에 있다. 그 뒤 0:593 ~ 0:724가 패드다. 패드 가운데
둘은 `ret_0`이 아니라 `jump`로 끝난다.

```
0:624 .dtor_str: destruct [%32]
0:629 .dtor_str: destruct [%32]
0:631 .jump: jmp @593                         # 인라인된 print 안의 지점: 안쪽 지역을 정리하고 호출 자리의 패드로
...
0:698 .dtor_str: destruct [%32]
0:700 .jump: jmp @662
```

읽을 것.

- `ret_gen`의 `%6..%10`이 힙으로 옮길 프레임 범위다. 끝(`%10`)은 `endFunc`가 `max_regs`로 채운 값이다(4.2절).
- generator의 끝을 알리는 `none`은 `memsetz` + `store_64`로 반환 슬롯 `%0..%1`을 채운다. payload 쪽을 0으로 만드는
  `memsetz`는 0.5.10 덤프에 없던 줄이다. 그때는 tag만 썼다.
- `ret_y`의 `resume_off`는 다음 `next()`가 재개할 명령까지의 거리이고, 블록 배치가 끝난 뒤
  채워진다(`checkResumeOffset`).
- 패드의 `jump`는 인라인된 본문의 패드에서 호출 자리의 패드로 넘어가는 점프다(4.9절). 0.5.10에는 이 꼴이 없었고,
  패드마다 바깥 정리를 되풀이했다.
- fiber 쪽 명령은 `fiber_resume`과 `suspend_op`, `fiber_end`다. `steps`는 평범한 함수이고 `fiber steps('a')`가 그것을
  fiber의 뿌리 프레임으로 올린다(07장).

### 6.11 컴파일러 한계

| 프로그램 | 0.5.13(실행 확인) | 0.5.10 |
|---|---|---|
| 지역 257개(`e12_locals.cy`) | 'CompileError: Too many local variables. A function can have at most 256 locals, including hidden temporaries.' 위치 258:5 | 같다 |
| 65,536바이트 문자열 리터럴(`e12_str.cy`) | 'CompileError: The string literal is too long. A string literal can have at most 65535 bytes. Split it and join the parts at run time.' 위치를 한 번 찍는다 | 같은 문구, 위치를 두 번 찍었다 |
| 본문이 32767유닛을 넘는 `while`(`e11_big.cy`, 9,005줄) | 'CompileError: The function body is too large. A jump can span at most 32767 bytecode slots. Move part of the body into another function.' 위치 3:5(`while`) 한 번 | 같은 문구, 위치를 두 번(함수 머리 1:1과 `while`) |
| 본문이 45,000유닛인 `if`(`e11_bigif.cy`) | 컴파일되고 `26995`를 찍는다. 앞으로 가는 조건 점프는 65535유닛까지다 | 같다 |
| `[8000]int` 지역 아홉 개(`e12_frame.cy`) | 'CompileError: The function's locals and temporaries are too large. A function frame can hold at most 65535 slots of 8 bytes. Keep large data in a slice (`[]T`).' 위치 10:5(`a8`) | Zig 'panic: integer overflow'로 호스트가 죽는다(종료 코드 134) |

지역 변수 256개 한계는 트리 IR의 지역 변수 id 폭에서 온다(`checkLocalLimit`, `src/sema_local.zig:282`). MIR의 지역 변수
수에는 그런 한계가 없지만(합치기만 1,024개에서 멈춘다) sema가 먼저 막는다. 점프 한도는 lib-test 'Jumps past the one-slot
offset are compile errors, not panics or runtime crashes.'(`src/lib_test/compile.zig:334`)가 지킨다(회귀 시험 확인:
lib-test 전체 통과). 프레임 한도의 컴파일 오류는 0.5.11의 N-24 수정이 넣었다.

진단 위치가 두 번 찍히던 결함은 0.5.13에서 사라졌다(실행 확인: 두 프로그램 모두 위치가 한 번). 등록부의 진단 묶음 S-10
가운데 이 장의 몫이다. 어느 커밋이 고쳤는지는 추적하지 않았다.

### 6.12 덤프가 피연산자를 찍지 않는 명령

```cy
fn f(a int, b int, x float, k i32) -> int:
    m := a % b
    n := int(x)
    q := a ** 2
    return m + n + q + int(k)

h := f
print(h(7, 3, 2.5, i32(70000)))
```

출력(실행 확인): `70052`.

```
0:88  .fn_vm:                                 # h := f. 피연산자 없음
0:93  .const_32:                              # i32(70000). 피연산자 없음
0:97  .mov: %6 = %1
0:100 .const_16s: %7 = 7
0:103 .const_16s: %8 = 3
0:106 .const_64: %9 = 4612811918334230528     # 2.5의 비트
0:112 .call_ptr: ?..%3 = %6(%7..)
...
--0 `fn f`
0:156 .chk_stk: ret=1, frame=18
0:159 .imod:                                  # a % b
0:163 .f2i:                                   # int(x)
0:166 .mov: %16 = %5
0:169 .const_16s: %17 = 2
0:172 .call: %11 = Int.**(%16..%18) 7
0:177 .add_ovf: %13 = %9 + %10 i64
0:182 .add_ovf: %12 = %13 + %11 i64
0:187 .sext: %14 = sext(32, %8)
0:191 .add_ovf: %0 = %12 + %14 i64
```

`write_inst`(`src/bytecode.zig:223`)의 `switch`에 case가 없는 명령은 이름만 찍힌다. 0.5.13에서 다시 세어 보니,
피연산자가 있는데 case가 없는 명령은 0.5.10과 같은 21개다: `const_32`, `mov_n`, `fmod`, `fmod32`, `mod`, `imod`, `pow`,
`not`, `f2i`, `f32_2i`, `i2f`, `i2f32`, `u2f`, `u2f32`, `fabs`, `f32abs`, `fn_vm`, `fn_host`, `extern_func`, `gen_end`,
`retain_nz`(목록은 코드 판독으로 만들었고, 위 덤프의 넷은 실행 확인). 새로 든 `global_addr`에는 case가 있다. 이 결함은
등록부에 S-11로 그대로 열려 있다. 등록부의 29개는 `ret_0` · `end` · `trap`처럼 찍을 피연산자가 없는 여덟을 더해 센 수다.
위 덤프에서 `m`과 `n`이 어느 레지스터에 놓였는지는 뒤의 `add_ovf %13 = %9 + %10`에서 거꾸로 읽어야 한다.

## 7. 0.4.2 → 0.5.13: 무엇이 왜 바뀌었나

### 7.1 변경 표

| 릴리스 | 변경 | 근거 |
|---|---|---|
| 0.4.3 | 인라인 1 ~ 5단계(leaf → 본문 안 호출 → 중첩 깊이 3 · `#[inline]` → 루프 → 호출 지점 규칙), 레지스터 안 레코드 필드, `&지역` 인자 묶기, `fresh` 목적지, `and_64`, `jump_t` 수정, `enter_jit` · JIT 삭제, `mainStackSize` 수정 | `project_bc_inline.md`, `project_bc_register_fields.md`, `docs/releases/0.4.3.md`, F-61 |
| 0.4.4 | 컴파일러 한계(지역 변수 256, 매개변수 255, 필드 255, 점프 거리, 문자열 길이)를 Zig panic · 오동작에서 컴파일 오류로. 스택 이동 보정이 main 프레임 · 간접 호출을 빠뜨리던 결함을 고침. 쓰이지 않던 상수 풀 삭제 | `project_compiler_limits.md`(F-08 · F-09 · F-24), `project_stack_ptr_patch.md`(F-10), F-61 |
| 0.4.5 | `asr` 명령 | F-83 |
| 0.4.7 | stackful fiber 명령 셋 | `project_coroutines.md` "Fiber 구현" |
| 0.4.8 | 피연산자 평가 순서 left-to-right | `project_eval_order.md`(F-98) |
| 0.4.9 | cancel pad와 `cancel_table`, `u2f` · `u2f32` | `project_coroutines.md` "취소 구현", `docs/releases/0.4.9.md` |
| 0.4.13 | 스택 이동 보정의 wasm32 · 벡터 payload · 패드 레이아웃 · 절반 case(F-156 ~ F-159) | `project_stack_ptr_patch.md` |
| 0.4.19 | C 백엔드(`-tcc` · `-cc`, `src/aot.c`, `cgen.zig`의 프로그램 생성 쪽) 삭제 | `docs/releases/0.4.19.md`, `project_direction.md` "백엔드"(F-195) |
| 0.5.0 | 부호 있는 정수 overflow 검사 명령 다섯, `idiv`의 폭, 다중 대입 | `project_int_overflow.md`(F-219 · F-220), `project_multi_assign.md` |
| 0.5.7 | `chk_err_set` | `project_error_sets.md` |
| 0.5.10 | std · core 본문을 닿을 때만 sema · 생성 | `project_startup_compile_cost.md` |
| 0.5.11 | 프레임 · 크기의 16비트 한도를 컴파일 오류로(N-24). 관리 타입 전역 변수의 주소를 `global_addr`로(spawn 스레드에서 panic, O-1 · O-2). 값을 거친 `#[bind]` 호출에도 `chk_err_set`(O-15). struct의 좁은 필드 사이 바이트를 0으로(`memsetz`, O-21). 죽은 코드 정리: "목적지가 임시" 힌트 비트, "u8 register window" 주석 | `docs/releases/0.5.11.md`, `project_spawn_globals.md`, `project_error_sets.md` |
| 0.5.12 | 트리 IR → MIR → 바이트코드 경로가 기본. 인라인 · 레지스터 필드 · 복사 제거가 MIR로 옮겨 옴. 포인터 레이아웃을 지점별 저장소 활성으로 만듦. `cyber compile` 덤프 모양이 바뀜 | `project_mid_ir.md`, `docs/specs/2026-12-14-mid-ir-plan.md`, `docs/releases/0.5.12.md` |
| 0.5.13 | 옛 트리 경로(`bc_gen.zig`, 2,874줄)와 `-Dmir` 빌드 옵션 삭제. 방출기를 `bc_emit.zig`로, 드라이버를 `codegen.zig`로. 긴 산술 체인(`a + b + c ...`)이 중첩 깊이 한도에 걸리지 않게(N-128) | `project_mid_ir.md` "트리 경로 삭제", `docs/releases/0.5.13.md` |

### 7.2 C 백엔드 제거의 의미

C 백엔드는 IR에서 C를 만들어 TinyCC나 시스템 C 컴파일러로 넘기는 두 번째 백엔드였다. 0.4.19에서 확인해 보니 어떤
스크립트도 컴파일하지 못했다(`print(1.5)` 한 줄이 'CompileError: Expected function implementation.'). IR도 문장 30개 중
21개, 식 73개 중 56개만 다뤘다. 부호 있는 산술, 클로저, `switch` 식, generator, fiber가 없었다. 되살리는 일이 "백엔드를
새로 만드는 크기"라고 판단해 지웠다. 이 삭제가 이 장에서 뜻하는 것은 셋이다.

1. IR의 의미를 정의하는 구현이 바이트코드 생성기 하나가 되었다. 두 백엔드의 결과를 비교하는 differential testing의
   기회도 함께 사라졌다. 그 기회는 0.5.12의 이주 기간에만 잠깐 돌아왔다. 트리 경로와 MIR 경로가 함께 있는 동안 두 경로의
   출력을 비교하는 퍼저 축과 `-Dmir` 빌드가 있었다. 이주 중에 나온 결함 대부분(N-43 ~ N-128 가운데 MIR 계통)이 그 비교와
   리뷰에서 나왔다(기록 인용, `project_mid_ir.md`). 0.5.13에서 트리 경로를 지우며 기회는 다시 사라졌다.
2. 생성기가 IR을 해석하는 방식(평가 순서, 좁은 정수의 위쪽 비트 규약, 해제 위치)이 사실상의 사양이다. 지금은 그 해석이
   `mir_lower.zig`에 모여 있고, MIR의 꼴이 그 사양을 한 번 더 적은 문서 구실을 한다.
3. 네이티브 경로는 "다시 한다면 LLVM으로 새로"(`project_direction.md`)다. `cgen.zig`의 남은 1,052줄은 FFI(`#[extern]`
   바인딩의 C 래퍼 생성)용이다.

### 7.3 옛 04장 발견의 현재 상태

| 옛 기록 | 지금 |
|---|---|
| 7.1 스택 이동 때 main 프레임 · 간접 호출의 포인터 미보정(F-10) | 0.4.4 `c94f1569`에서 고침. 6.6절이 재현 프로그램을 돌려 `42` · `20043`을 확인(실행 확인). MIR 경로는 레이아웃을 지점별 저장소 활성으로 다시 만든다(4.10절) |
| 7.2 지역 257개, 점프 16비트, 문자열 16비트 길이가 Zig panic · 세그폴트 · 잘림(F-08 · F-09 · F-24) | 0.4.4에서 모두 컴파일 오류. 6.11절(지역 변수 · 문자열 · 점프, 실행 확인). 0.5.11이 프레임 크기 한도를 더했다(N-24) |
| 7.3 `mainStackSize`가 `0xAAAA` | 0.4.3 `07e66fad`에서 고침. 지금 자리는 `mir_bc.genMainBlock`(`src/mir_bc.zig:96`) |
| 7.4 `write_inst`의 어긋남(F-62) | 위치 어긋남은 0.4.3에서 고쳤다. case 자체가 없는 명령 21개는 0.5.13에서도 피연산자를 찍지 않는다(6.12절, S-11 열림) |
| 7.4 `ByteCodeBuffer.clear()`, 상수 풀, `selectForDstInst` 등 죽은 코드(F-61) | `clear()`는 0.4.3(`bc169c5b`), 상수 풀과 `selectForDstInst`는 0.4.4(`7a7ee183`)에서 삭제 |
| 7.4 `inline_max_reg_end`의 "Registers are u8 indexed by the VM" 주석 | 0.5.11에서 고쳐 썼다. 지금 주석은 "It is a choice, not the register width: `Reg` and the `chk_stk` frame size are u16"이다(`src/inline_policy.zig:37-39`) |
| 2.8 "목적지가 임시" 힌트 비트는 JIT만 읽는다 | 0.5.11에서 비트와 `pushCode2` · `pushFCode2`를 지웠다(코드 판독) |
| 2.10 인라인은 한 단계 | 0.4.3에서 중첩 깊이 3. 0.5.12부터 낮추기 단계가 한다(4.11절) |
| 0.5.10 판 8절 5 · 6 "생성기가 liveness를 모른다", 인라인의 `mov` 사슬 | 0.5.12에서 저장소 수명 구간과 값 활성 기반 합치기가 들어왔다. 6.1절 · 6.9절의 사슬과 임시가 사라졌다(실행 확인). S-12는 부분 해소(8절 6) |

### 7.4 트리 경로에서 MIR 경로로(0.5.11 ~ 0.5.13)

결정(`project_mid_ir.md`, 2026-12-14)이 문제로 든 것은 코드 생성이 아니라 검사였다. sema는 AST를 한 번 걸으며 이름 해소,
타입 검사, move와 초기화 추적, lifetime과 borrow 검사, 소멸 삽입, IR 구성을 동시에 했다. 흐름에 민감한 성질을 그 통과
안에서 손으로 추적하면서 "같은 모양의 결함"이 되풀이됐다. 고른 답은 트리 IR 뒤에 CFG 기반 MIR을 두는 것이다. 먼저 코드
생성을 옮기고, 그 뒤에 검사를 단계적으로 옮긴다.

| 단계 | 내용 | 0.5.13의 상태 |
|---|---|---|
| 0 | MIR 모델 · 출력기 · 검증기(`mir.zig`) | 있음 |
| 1 | 낮추기와 MIR → 바이트코드(`mir_lower.zig`, `mir_bc.zig`), 인라인 · 레지스터 필드 | 있음. 모든 함수가 이 경로 |
| 2 | 복사 제거(`mir_coalesce.zig`), 주소 전달(`mir_opt.zig`), 호출 슬롯 배치 | 있음 |
| 3 ~ | drop 위치 계산, move · 초기화 · borrow 검사를 MIR 위 데이터 흐름으로 | 없음. sema에 그대로다(03장 · 06장) |

결정 문서는 기본 전환(0.5.12, 2026-12-18)과 트리 삭제(0.5.13, 2026-12-20) 때의 측정을 적어 두었다(기록 인용). 시작
시간은 +9%, 큰 예제의 `cyber compile`은 +26 ~ +37%다. 벤치 본문은 `for`가 −9%, `heap`이 −10%, 나머지가 ±3%다. 이번
판에서 다시 잰 값(프로세스 전체, hyperfine 중앙값, macOS aarch64)은 다음과 같다.

| 측정 | 0.5.10 | 0.5.13 | 비고 |
|---|---|---|---|
| `print(1)` 실행 | 64.4M 명령어, 11.5 ms | 75.2M, 12.2 ms | 명령어 +17% |
| `use os` + `print(1)` 실행 | 93.9M, 14.3 ms | 102.0M, 16.7 ms | +9% |
| `cyber compile examples/fmt.cy` | 257.4M, 34.2 ms | 346.7M, 38.7 ms | +35% |
| `cyber compile examples/port_scanner.cy` | 232.1M, 28.7 ms | 370.0M, 46.8 ms | +59% |

두 예제 파일은 두 버전에서 내용이 같다(실행 확인: `cmp`). 그러나 이 표의 증가분 전부를 MIR의 비용으로 읽으면 안 된다. 두
버전의 차이에는 MIR만이 아니라 0.5.11 ~ 0.5.13의 core · std 변화(전역 변수의 소멸을 지원하는 함수 등, 4.1절의 함수 수)가
섞여 있다. 결정 문서의 수치는 같은 커밋에서 `-Dmir`을 켜고 끈 비교였고, 그 옵션이 0.5.13에 없어 다시 잴 수 없다.

방향은 일치한다. 컴파일은 느려졌다. 낮추기, 배정의 데이터 흐름, 합치기의 세 패스가 더 있기 때문이다. 생성된 코드는 조금
짧고 빠르다(4.11절 표의 `for` · `heap`, 6.1절의 유닛 수).

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 검증기 없는 신뢰. 바이트코드는 같은 프로세스의 컴파일러가 만들고 곧바로 실행하며, 저장 · 로드 경로가 없다. 그래서
   Wasm · JVM식 verifier가 없어도 공격 표면은 컴파일러 버그에 한정된다. 그러나 명령 길이(`getInstLenAt`)와 VM의
   `pc += N`이 두 곳에 따로 적혀 있고, enum 위치와 `JENTRY` 위치도 그렇다. 어긋나면 조용히 다른 명령이 실행된다. MIR에는
   검증기(`mir.verify`)가 생겼지만 Trace 빌드에서만 돌고, 보는 것은 MIR 본문의 모양이지 낸 바이트코드가 아니다. Debug
   빌드에서 생성된 각 함수를 검사하는 패스는 여전히 싸고 효과가 크다(제안). `getInstLenAt`으로 함수를 걸으며 opcode
   경계와 점프 목적지가 명령 시작인지, 레지스터 번호가 프레임 크기 안인지 확인하는 패스다.
2. pointer layout의 완전성. 레이아웃이 빠진 지점에서 스택이 옮겨지면 dangling borrow가 된다. 이 결함은 F-10, F-156 ~
   F-159, 그리고 MIR 이주 중에 찾은 N-86 · N-89 · N-95로 거듭 드러났다. 레이아웃은 맞지만 스택을 옮기는 코드가 틀린 것도
   있었다(N-77 · N-100). 0.5.10 판이 의심 지점으로 남겨 둔 extern 함수 포인터 호출은 닫혔다. `genCall`이 그 지점에도
   레이아웃을 남기고(코드 판독), 콜백 안에서 스택이 자라는 경우는 N-77로 고쳐졌다(등록부).

   검증 수단은 여전히 "20000단계 재귀가 우연히 재할당을 일으키는 것"에 기댄다. 스택이 자랄 때마다 강제로 옮기는 테스트
   모드는 코드에서 찾지 못했다(코드 판독: `thread.zig` · `build.zig`에 그런 설정이 없다). Go runtime은 이 부류의 버그를
   잡는 디버그 장치를 `runtime/stack.go`에 둔다: `stackPoisonCopy`, `stackFaultOnFree`, `stackForceMove`. 레이아웃이
   지점별 활성 집합에서 나오게 된 지금은 그런 장치의 가치가 더 크다. 집합이 틀리면 살아 있는 borrow가 표시에서 빠지고,
   그 오류는 스택이 실제로 옮겨질 때만 보인다.
3. 보수적 지도 + 값 범위 검사. 스택을 옮길 때는 포인터일 수 있는 슬롯의 값이 옛 스택 범위면 고친다. 그래서 표시된 슬롯이
   포인터가 아닌 값을 담고 있고 그 값이 우연히 범위 안이면 잘못 고쳐진다. 그런 슬롯은 설정 전 필드, 조건이 넘쳐 빠진
   태그 검사, side code에서 슬롯을 나눠 쓰는 지역 변수에서 나온다. 확률은 낮지만 증명된 것은 없다.
4. cancel pad 밖의 값. sema가 패드를 만드는 시점에 모르는 소유 값은 취소 때 누수된다. 등록부에 열린 것이 넷이다.
   - 이미 쓰인 반환 슬롯의 값(N-65)
   - 인덱스 인자의 평가가 뒤로 밀렸을 때, 앞서 만든 다른 인자의 값(N-69)
   - 우변을 계산한 뒤에 자리를 구하는 호출이 도는 경우의 우변 값(N-71)
   - void 인자의 평가가 뒤로 밀렸을 때, 이미 만든 뒤 인자의 값(N-81)

   "누수는 있어도 이중 해제는 없다"는 sema가 지역 변수의 상태를 관리하는 방식에서 나오는 성질이다. MIR은 이것을
   구조적으로 검사할 자리를 만들었다. 패드 블록이 CFG 안에 있으므로, 패드가 정리하는 지역 변수의 집합이 그 간선에서
   초기화된 소유 지역 변수의 집합과 같은지를 데이터 흐름으로 확인할 수 있다. 그 검사(계획의 3단계, drop elaboration)는
   아직 없다.
5. 다중 슬롯 값의 복사 비용. `str` 하나가 3슬롯이고 6.5절에서 `mov_3`이 반복된다. 합치기는 지역 변수 전체의 복사만 본다.
   그래서 보간이 인자 배열의 원소로 문자열을 넣는 꼴(집합체의 필드로 들어가는 값)은 그대로 복사된다. `print`가
   `copy_str`을 두 번 내는 것도 남았다(실행 확인: 6.5절 예제의 `print[str]` 덤프). Swift는 큰 값 타입을 ABI 수준에서
   간접 전달로 바꾸고, Rust는 MIR의 destination propagation과 LLVM에 맡긴다.
6. 남은 상수 배 비효율(S-12, 부분 해소). 사라진 것과 남은 것이 있고, MIR 경로가 새로 남기는 것도 있다.
   - 사라진 것: 인라인 뒤의 `mov` 사슬(6.1절), 다중 대입의 임시(6.9절), `@destruct[str]`의 `add_i16 … + 0`(0.5.10 덤프
     15곳, 0.5.13 덤프 0곳. 실행 확인).
   - 전부터 남은 것: 즉치형이 없는 `x - k`(6.3절), `print`의 `copy_str` 두 번.
   - MIR 경로가 새로 남기는 것: box를 scratch에 만든 뒤 지역 변수로 옮기는 `mov`(6.5절 `heap`), 필드에서 꺼낸 값의
     `mov`(6.8절), 패드의 `addr` + `mov` + `call`(6.5절), 빈 `goto` 블록(바이트코드에는 없지만 MIR에 남는다).

   6.10절 예제에서는 청크 0의 `mov` 계열이 97개에서 114개로 오히려 늘었다. 패드 때문이다.
7. superinstruction의 선택. 지금은 측정을 보고 손으로 골랐다(`add_i16`, `add_mul_i16`, `and_64`). 다음이 후보다.
   - 뺄셈 즉치. `x - k`를 `add_i16_ovf -k`로 바꾼다. overflow 조건은 같다. `-k`가 i16 즉치에 들어가지 않는
     `k = -32768`만 빼면 된다.
   - 음수 즉치 상수(`const_16s`의 부호 있는 범위).
   - 비교 + 조건 점프 융합. MIR에서는 `switch_`의 판별식이 바로 앞 `compare`의 임시인 꼴을 패턴으로 잡기 쉽다.

   opcode가 145개이고 `u8` opcode 공간에 여유가 있지만, dispatch 표가 커지면 i-cache 압박이 는다. 프로파일에서 빈번한
   쌍을 뽑는 방식의 자동 선택은 없다.
8. 덤프 도구(S-11, 열림). 6.12절의 21개 명령은 덤프에서 피연산자가 보이지 않고, `idiv`의 폭도 찍히지 않는다. 결정
   문서들이 성능 근거로 "덤프 명령 줄 수"를 쓰는 만큼, 덤프의 정확성은 곧 측정 도구의 정확성이다. MIR
   덤프(`CYBER_MIR_DUMP`)는 Trace 빌드에서만, 함수 이름 하나로만 켤 수 있다. 릴리스 바이너리의 `cyber compile`에는 MIR을
   찍는 옵션이 없다.
9. 코드 크기. cancel pad가 호출 지점마다 붙는다. 0.5.10 판이 제안한 "패드의 꼬리 공유"는 반쯤 이루어졌다. 같은 정리를
   하는 지점은 블록 하나를 함께 쓰고(4.9절 `print[int]`), 인라인된 본문의 패드는 바깥 패드로 `jump`한다(6.10절). 그러나
   한 함수 안에서 긴 패드의 꼬리가 짧은 패드와 같은 경우는 여전히 각자 되풀이한다. 6.5절 `work`의 패드들이 그 예로, 빈
   마지막 패드를 빼면 모두 `r`의 소멸로 끝난다. 패드 하나의 크기는 커졌다(4.9절). 인라인이 남기는 증가분은 +13 ~
   +14%다(4.11절).
10. MIR의 절반. 결정의 동기였던 검사의 이주(move · 초기화 · borrow · drop)는 시작되지 않았다. 지금의 MIR은 sema가 이미
    정한 해제 위치와 패드를 옮겨 적을 뿐이고, sema의 흐름 분석이 틀리면 MIR도 그대로 틀린다. 컴파일 시간의 비용(7.4절)은
    이미 냈다. 그 대가로 받기로 한 것 가운데 받은 것은 코드 생성 쪽뿐이다. `bc_emit.zig`의 트리 시절 잔재(`GenValue`,
    `Proc`당 `Block`, `bc_local_map`)와 `mir_lower.zig` 머리 주석의 낡은 범위 설명도 정리 대상이다.
11. 프레임 한도의 재시도. 프레임이 65535슬롯을 넘으면 정책 넷을 차례로 다시 돈다(4.3절). 그래서 넷이 모두 넘치는 함수는
    컴파일 시간이 네 배가 된 뒤에야 오류가 난다. 큰 고정 배열 지역 변수가 원인이면 첫 시도에서 알 수 있는 경우다(코드
    판독, 재지 않음).

## 9. 이해도 확인 Q&A

### Q1. 0.5.10의 생성기에는 liveness 분석이 없었다. 그런데도 레지스터를 재사용할 수 있던 근거는 무엇이고, 0.5.12의 배정은 무엇을 더 아는가?

A: 옛 근거는 임시의 lifetime이 식 트리의 구조와 일치한다는 사실이다. 식 생성의 재귀가 반환되면 그 하위 식의 임시는 더
쓰이지 않는다. 그래서 임시를 반납하고, 다음 피연산자가 같은 번호를 쓴다. 지역 변수는 블록 단위로 반납됐다. 이 방식은 두
경우를 놓쳤다. 이름 있는 지역 변수의 lifetime이 블록보다 짧은 경우와, 값이 한 슬롯에서 다른 슬롯으로 옮겨진 뒤 원본이
죽는 경우(`mov` 사슬)다.

MIR의 배정은 두 가지를 더 안다. 하나는 저장소 수명(`storage_live` · `storage_dead`에서 나온 may-live 구간)이다. 이것으로
"이 슬롯을 지금 누가 쥐고 있는가"를 트리 모양과 무관하게 알고, 프레임 크기를 줄인다. 다른 하나는 값 활성(후진 데이터
흐름)이다. 이것으로 "복사의 양쪽이 서로 다른 값을 동시에 가진 적이 있는가"를 알고, `mov` 수를 줄인다. 여전히 모르는 것은
구간 안의 빈 곳(한 지역 변수가 죽었다 다시 사는 사이)과 지역 변수의 일부(필드)에 대한 복사다.

### Q2. 반환 슬롯을 프레임 맨 앞에 두는 설계(`chk_stk`가 fp를 당긴다)의 이득과 대가는?

A: 이득은 반환값 복사가 없다는 것이다. 피호출자가 `%0`에 쓴 값은 그대로 호출자의 반환 슬롯에 있다. 배정이 목적지 지역
변수에 그 슬롯을 주면(`wantFrameSlots`) `mov`조차 없다. 대가는 넷이다.

1. 모든 함수가 `chk_stk`로 시작해야 하고, 피호출자 코드가 자기 반환 크기를 알아야 한다.
2. 반환 슬롯이 호출 정보보다 아래에 있다. 그래서 `RET_N`이 반환 크기를 피연산자로 받아 복귀 정보의 위치를 계산한다.
3. 반환 슬롯이 0으로 초기화되지 않으므로 외부 관찰자가 쓰레기 값을 본다(6.4절). Cyber에는 스택을 스캔하는 GC가 없어
   이것이 건전성 문제가 되지는 않는다.
4. 목적지 지역 변수가 반환 슬롯을 겸하려면 조건이 붙는다. 피호출자는 취소되기 전에도, 반환 전에도 그 슬롯을 쓸 수 있다.
   그래서 옛 값이 패드에서 필요하거나 주소가 잡힌 지역 변수는 겸할 수 없다(4.5절).

### Q3. 인라인이 트레이스를 보존하는 장치를 설명하고, MIR 경로가 그 장치에서 바꿔야 했던 것을 들어라.

A: 인라인마다 `funcs_debug`에 callee 항목을 만든다. 본문 명령의 디버그 심볼은 callee 프레임과 callee 소스 위치로
기록하고, `inline_sites`에는 pc 구간과 부모 구간을 남긴다. `allocStackTrace`는 pc를 포함하는 가장 안쪽 구간에서 부모를
따라 프레임을 펼친다.

0.5.10에서는 인라인된 본문이 연속한 pc 구간 하나였다. 0.5.10 판의 이 답은 "본문 명령을 다른 위치로 옮기는 변환을 넣으면
구간이 연속이 아니게 되어 깨진다"고 적었는데, MIR 경로가 바로 그 변환을 한다. 패드는 본문 뒤로 가고 블록은 배치 순서로
놓인다. 그래서 site 하나가 조각 여러 개를 가질 수 있게 바꿨다. 배치상 연속한 조각마다 항목을 하나씩 열고 닫으며,
조각끼리는 site의 부모 관계대로 중첩된다(4.11절).

### Q4. overflow 검사를 별도 opcode로 둔 것과, 검사 없는 `add` 뒤에 `jump_if_overflow`를 두는 것을 비교하라.

A: 별도 opcode는 dispatch 한 번에 연산과 검사를 끝내고, 정상 경로에 명령이 늘지 않는다. 대가는 opcode 수(다섯 개)와,
`bits` 피연산자 때문에 늘어난 명령 길이(4 → 5유닛)다. 플래그 기반 분기를 쓰면 VM 슬롯에 플래그 상태가 없어 결과를 다시
계산해야 하고, dispatch가 하나 늘어난다.

폭 피연산자 하나로 `i8` ~ `i64`를 같은 opcode로 처리한 것은 좁은 정수의 위쪽 비트가 미정이라는 규약(4.4절)과 맞물린다.
검사 명령이 입력을 직접 부호 확장하므로 생산자가 정규화할 필요가 없다. 검사하는지 감기는지의 구분은 MIR에서 연산 이름이
아니라 타입에 실린다(`add`는 타입이 부호 있는 정수면 검사, `wadd`는 언제나 감김).

### Q5. cancel pad는 "정상 경로에 명령을 더하지 않는다". 그 주장이 성립하는 범위와 성립하지 않는 비용은?

A: 성립하는 범위는 명령 실행 수다. 패드는 함수 본문 뒤의 side code이고 정상 실행은 그곳에 닿지 않는다. 표도 취소 때만
조회한다. 성립하지 않는 비용은 넷이다.

1. 코드 크기. 6.5절 `work`에서 패드가 본문보다 길다.
2. 컴파일 시간. sema의 `semaCancelPad`, 낮추기의 패드 블록, 배정에서 side code를 따로 다루는 일이 든다.
3. 인라인 제약. `inlineKeepsCancel`이 소멸 루틴과 일반 함수의 혼합을 막고, 패드 안에서는 인라인하지 않는다.
4. 배정 제약. 패드에서 옛 값이 필요한 지역 변수는 호출의 반환 슬롯을 겸할 수 없고, 본문에서 살아 넘어온 지역 변수의
   슬롯은 side code가 못 쓴다.

C++ zero-cost 예외도 같은 트레이드오프를 고른다. 실행 시간 대신 크기와 표로 비용을 낸다.

### Q6. 스택을 옮기는 설계(Cyber, Go)와 옮기지 않는 설계(Rust 네이티브, 고정 크기 fiber 스택)를 borrow 의미론의 관점에서 비교하라.

A: borrow가 스택 주소인 한, 스택을 옮기면 모든 borrow를 찾아 고쳐야 한다. 이것은 GC가 포인터를 찾는 문제와 같은 구조다.
그래서 Cyber는 GC가 없는데도 GC류의 포인터 지도(pointer layout)를 유지한다. 옮기지 않으면 지도가 필요 없다. 그 대신 스택
크기를 미리 정해 fiber 수만큼 메모리를 예약해야 하고, 넘치면 guard page에 의존한다.

Cyber는 fiber 스택을 512바이트에서 시작해 키우는 쪽을 골라 fiber를 싸게 만들었다(`src/thread.zig:41`). 그 대가가 F-10 ·
F-156 ~ F-159 · N-77 · N-86 · N-89 · N-95 · N-100 계열의 결함이다. 대안으로 borrow를 (스택 id, 오프셋)으로 표현하면 스택
이동에 강하지만 모든 역참조가 비싸진다.

### Q7. `a, b = b, a + b`가 0.5.10에서 명령 넷, 0.5.13에서 셋인 이유를 설명하라. 둘로는 줄일 수 없는가?

A: sema는 두 버전 모두 오른쪽 값을 숨은 지역 변수 둘에 먼저 계산한다(`t1 = b; t2 = a + b; a = t1; b = t2`). 0.5.10의
생성기는 문장 하나 단위로 코드를 냈고, 숨은 지역 변수와 이름 있는 지역 변수의 관계를 몰라 넷을 그대로 냈다. 0.5.13의
합치기는 `t1`이 `b`의 복사이고, `b`가 다시 쓰이기(`b = t2`) 전에 `t1`의 마지막 읽기(`a = t1`)가 끝난다는 것을 안다.
그래서 둘을 한 슬롯에 둔다. `t1 = b`가 사라져 셋이다(6.9절).

둘로는 줄일 수 없다. 새 `a`(옛 `b`)와 새 `b`(옛 `a + b`)는 서로 다른 값이다. `a + b`를 계산하려면 옛 `a`와 옛 `b`가 모두
필요하므로, 결과를 `a`나 `b`의 슬롯에 바로 쓰면 한쪽을 잃는다. 순환이 있는 parallel move에는 임시 하나가 필요하다는
고전적 결과와 같다. 덧셈이 `b = a + b`의 제자리 꼴이 되도록 순서를 바꿔 `t = b; b = a + b; a = t`로 내도 셋이다.

### Q8. Cyber 바이트코드를 파일로 저장해 배포하는 기능을 넣는다면, 이 장의 어떤 설계가 먼저 막히는가?

A: 세 곳이다.

1. 절대 주소. `call`의 u48 대상, `const_str`의 48비트 포인터, 전역 변수의 주소(`const_64`와 `global_addr`),
   `call_host`의 호스트 함수 포인터, `chk_err_set` · `global_addr`의 컴파일러 객체 포인터가 모두 프로세스 주소다. 재배치
   표를 저장 형식으로 남겨 로드 때 다시 적용해야 한다.
2. 검증. 신뢰하지 않는 입력이 되므로 명령 경계, 점프 목적지, 레지스터 번호 < 프레임 크기, 타입별 슬롯 사용을 검사하는
   verifier가 필요하다. 레지스터 VM의 검증은 각 슬롯의 타입 상태를 pc마다 추적해야 해서 Wasm의 스택 검증보다
   무겁다(Dalvik의 verifier가 그 선례다).
3. 부가 표. 포인터 레이아웃과 cancel 표가 틀리면 메모리 안전이 깨지므로, 이 표들도 검증 대상이 된다.

저장 대상을 바이트코드가 아니라 MIR로 삼는 길도 있다. MIR은 주소가 아니라 심볼을 가리키고 `mir.verify`라는 출발점이
있다. 다만 지금의 MIR은 arena 안의 포인터 그래프이고 직렬화 형식이 없다.

### Q9. MIR의 `drop`과 `suspend_`는 왜 문장이 아니라 terminator인가?

A: 둘 다 그 지점에서 "이 프레임 아래로 스크립트 코드가 돌 수 있고, 그동안 fiber가 멈췄다가 취소될 수 있는" 곳이기
때문이다. `drop`은 참조 계수가 0이 되면 사용자 `@deinit`을 부른다. 취소되면 제어는 다음 문장이 아니라 패드로 간다. 곧 그
지점에서 나가는 간선이 둘(정상 `next`, 취소 `cancel`)이고, 간선이 둘인 것은 블록의 끝이어야 한다.

이렇게 해 두면 패드가 CFG의 보통 블록이 된다. 그래서 배정이 "패드에서 어떤 지역 변수가 살아 있는가"를 본문과 같은 데이터
흐름으로 구한다(4.3절의 `pinned`, 4.5절의 반환 슬롯 조건). Rust MIR이 `Drop`과 `Call`을 terminator로 두고 unwind 간선을
붙이는 것과 같은 꼴이다.

## 10. 참고

논문 · 문서

- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "The Implementation of Lua 5.0", Journal of Universal Computer
  Science 11(7), 2005.
- Y. Shi, K. Casey, M. A. Ertl, D. Gregg, "Virtual Machine Showdown: Stack Versus Registers", ACM TACO 4(4), 2008, DOI
  10.1145/1328195.1328197. (초록 확인: 명령 수 −46%, 코드 크기 +26%, AMD64에서 switch dispatch 1.48배, inline-threaded
  1.15배. article 번호는 확인하지 못했다.) 학회판은 Y. Shi, D. Gregg, A. Beatty, M. A. Ertl, VEE 2005(코드 크기 +25%).
- R. K. Dybvig, R. Hieb, T. Butler, "Destination-Driven Code Generation", Indiana University Computer Science TR 302, 1990.
- P. J. Landin, "The Mechanical Evaluation of Expressions", The Computer Journal 6(4), 1964.
- G. J. Chaitin, "Register Allocation & Spilling via Graph Coloring", SIGPLAN Symposium on Compiler Construction, 1982.
- M. Poletto, V. Sarkar, "Linear Scan Register Allocation", ACM TOPLAS 21(5), 1999.
- T. A. Proebsting, "Optimizing an ANSI C Interpreter with Superoperators", POPL 1995.
- M. A. Ertl, D. Gregg, "The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level
  Parallelism 5, 2003.
- C. de Dinechin, "C++ Exception Handling for IA-64", First Workshop on Industrial Experiences with Systems Software
  (WIESS 2000), USENIX. (확인)
- H. Xu, F. Kjolstad, "Copy-and-Patch Compilation", OOPSLA 2021.
- A. Haas 외, "Bringing the Web up to Speed with WebAssembly", PLDI 2017.
- PEP 659, "Specializing Adaptive Interpreter"(CPython 3.11).
- V8 블로그, "Firing up the Ignition interpreter", 2016.
- Android 문서, "Dalvik bytecode" · "Dalvik executable instruction formats".
- Go 1.3 릴리스 노트(contiguous stack, 스택 값의 precise 스캔), Go `src/runtime/stack.go`(`copystack`, `adjustframe`,
  디버그 상수).
- rustc `compiler/rustc_mir_transform/src/dest_prop.rs`(destination propagation의 조건).
- Rust RFC 1211 "MIR", RFC 2094 "Non-lexical lifetimes". Swift `docs/SIL.rst`(SIL과 ownership SSA). (3.8절. 결정 문서의
  인용을 옮겼고, 이번 판에서 원문과 대조하지 않았다.)
- Itanium C++ ABI: Exception Handling.

저장소

- 결정: `docs/decisions/project_mid_ir.md`, `project_bc_inline.md`, `project_bc_register_fields.md`,
  `project_int_overflow.md`, `project_eval_order.md`, `project_multi_assign.md`, `project_compiler_limits.md`,
  `project_stack_ptr_patch.md`, `project_vm_validate.md`, `project_coroutines.md`("취소 구현", "`@deinit` 안의 취소"),
  `project_error_sets.md`, `project_spawn_globals.md`, `project_startup_compile_cost.md`,
  `project_direction.md`("백엔드").
- 계획: `docs/specs/2026-12-14-mid-ir-plan.md`(단계별 기록과 측정).
- 릴리스: `docs/releases/0.4.3.md`, `0.4.4.md`, `0.4.8.md`, `0.4.9.md`, `0.4.13.md`, `0.4.19.md`, `0.5.0.md`,
  `0.5.10.md`, `0.5.11.md`, `0.5.12.md`, `0.5.13.md`.
- 소스: `src/codegen.zig`, `src/mir.zig`, `src/mir_lower.zig`, `src/mir_opt.zig`, `src/mir_coalesce.zig`,
  `src/mir_bc.zig`, `src/bc_emit.zig`, `src/inline_policy.zig`, `src/bytecode.zig`, `src/chunk.zig`, `src/vm.c`,
  `src/vm.h`, `src/thread.zig`, `src/debug.zig`.
- 테스트: `src/test/functions/stack_grow_ptr_patch.cy`, `inline_*.cy`, `eval_order.cy`,
  `src/test/control_flow/multi_assign.cy`, `src/test/core/int_overflow.cy`, `src/lib_test/mir.zig`(MIR 모델 · 검증기),
  `src/lib_test/compile.zig`(점프 한도).
- 이어서 읽을 장: [05. VM 실행 루프](05-vm-runtime.md)(dispatch, `CHECKPOINT`, panic unwind, 스택 성장), [06. 메모리와
  ownership](06-memory-ownership.md)(해제 위치 결정, alias exclusivity), [07. 코루틴과
  동시성](07-coroutines-concurrency.md)(fiber 스케줄, 취소 의미).
