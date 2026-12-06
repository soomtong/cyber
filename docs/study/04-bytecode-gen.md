---
aliases: [바이트코드 생성, bc_gen, register-based VM, 호출 규약, cancel pad]
tags:
  - study
  - cyber
  - bytecode
  - register-vm
  - codegen
  - calling-convention
  - inlining
---

# 04. IR에서 바이트코드로: 레지스터 배정, 호출 규약, 인라인, 정리 경로

> 기준: Cyber 0.5.10, 커밋 `c2e4dbd0`. 소스 위치는 모두 이 커밋 기준이다.
> 대상 소스: `src/bc_gen.zig`(4,446줄), `src/bytecode.zig`(명령 정의 · 길이 · 덤프 · 부가 표), `src/chunk.zig`(명령 푸시 · 점프 패치 · 디버그 심볼), `src/vm.c` · `src/vm.h`(명령 의미의 정답), `src/thread.zig` · `src/debug.zig`(부가 표를 소비하는 쪽).
> 실행 환경: macOS aarch64와 Linux aarch64(musl 정적) ReleaseSafe 바이너리(`0.5.10-DEV build-0-local`). 실험의 출력은 두 바이너리의 실제 출력이다. "실행 확인"과 "코드 판독"을 구분해 적었다.
> 앞 장: [03. 의미 분석과 IR](03-sema-and-ir.md). 뒷 장: [05. VM 실행 루프](05-vm-runtime.md)가 이 장의 명령을 실행한다.

## 1. 한줄 요약

트리형 IR을 함수마다 `u16` 단위의 선형 명령 배열로 펴면서, 지역 · 인자 · 임시 · 반환값 모두에 fp 기준 슬롯 번호를 즉석에서 배정하고(전역 할당 알고리즘 없음), 호출자가 깔아 둔 인자 슬롯 위에 피호출자 프레임을 겹치는 호출 규약으로 `call`을 내고, 정상 경로 밖의 일(패닉 위치, 스택 이동 보정, fiber 취소 정리, 인라인 프레임 복원)은 전부 pc로 찾는 부가 표에 맡기는 단계다.

## 2. 이 장이 다루는 설계 문제

바이트코드 생성기는 다섯 가지를 결정한다.

| 결정 | 문제 공간 | Cyber의 답 |
|---|---|---|
| 값이 어디에 사는가 | stack VM(피연산자 스택), accumulator VM(암시 레지스터 하나), register VM(명령이 슬롯을 이름) | register VM. 슬롯은 태그 없는 8바이트이고, 값 하나가 슬롯 여러 개를 차지할 수 있다(`str` 3, `?int` 2) |
| 슬롯을 어떻게 고르는가 | graph coloring, linear scan, 혹은 할당 "문제"를 풀지 않는 스택식 배정 | 스택식 배정. `reg_end` 정수 하나를 올리고 내린다(4.3절) |
| 호출이 무엇을 복사하는가 | 인자 복사 + 새 프레임, 혹은 프레임 겹침 | 겹침. 인자 · 반환값을 복사하지 않고, 대가로 스택이 연속 배열이어야 하며 커질 때 스택 안 포인터를 고쳐야 한다(4.5절, 4.10절) |
| 호출 비용을 어떻게 줄이는가 | JIT, superinstruction, inline, quickening | 바이트코드 단계 inline과 손으로 고른 몇 개의 융합 명령(`add_i16`, `add_mul_i16`, `and_64`). JIT과 C 백엔드는 지웠다(4.12절) |
| 예외적 경로를 어떻게 다루는가 | 정상 경로에 검사 명령, 혹은 표 기반(zero-cost) | 표 기반. 디버그 심볼 표, 포인터 레이아웃 표, cancel 표, 인라인 구간 표를 pc로 찾는다. 정상 경로에 추가되는 명령은 overflow 검사와 경계 검사 같은 "의미상 필요한" 것뿐이다 |

다른 언어 구현이 고른 자리는 이렇다. CPython은 stack VM이고 3.11부터 명령을 실행 중에 특수화된 변종으로 바꿔 쓰는 specializing adaptive interpreter(PEP 659)를 둔다. V8 Ignition은 accumulator 하나와 레지스터 파일을 함께 쓴다. Lua 5와 Dalvik은 register VM이다. WebAssembly와 JVM은 stack 기반이되 검증기(validator / verifier)가 타입이 맞는 스택 높이를 정적으로 보장한다. Cyber는 정적 타입 register VM이면서 검증기가 없고, 컴파일러 출력을 신뢰한다.

## 3. 이론적 배경과 계보

### 3.1 stack VM과 register VM

stack-based VM은 Landin의 SECD 기계("The Mechanical Evaluation of Expressions", 1964)가 추상 기계로서의 원형이고, 바이트코드 형식으로는 Pascal P-code와 Smalltalk-80을 거쳐 JVM · CPython으로 이어진다. 피연산자를 암시 스택에서 꺼내 쓰므로 명령이 짧고 컴파일러가 피연산자 위치를 따질 필요가 없다. register-based VM의 대표는 Lua 5.0이다(Ierusalimschy · de Figueiredo · Celes, "The Implementation of Lua 5.0", J.UCS 11(7), 2005): 지역 변수를 activation record 안 "레지스터"에 고정하고 명령이 레지스터 번호를 직접 적는다. 같은 논문은 대가도 적는다: 명령이 피연산자를 이름해야 하므로 커지고(Lua 5.0은 4바이트 고정) decoding 비용이 붙는다. 정량 비교는 Shi 외의 "Virtual Machine Showdown: Stack Versus Registers"다(학회판 VEE 2005는 Shi · Gregg · Beatty · Ertl, 확장판 ACM TACO 4(4), 2008은 Shi · Casey · Ertl · Gregg). TACO판은 JVM 바이트코드를 레지스터형으로 번역해 실행 명령 수가 평균 46% 줄고 바이트코드 크기가 26% 늘며, AMD64에서 switch dispatch로 평균 1.48배, inline-threaded dispatch로 1.15배 빨라짐을 보였다. dispatch가 쌀수록 레지스터형의 이득이 줄어든다는 것이 이 결과의 두 번째 절반이다. Cyber는 레지스터 쪽을 골랐고(dispatch는 computed goto, 05장), 정적 타입이라 피연산자 형이 명령에 이미 박힌다는 점이 그 선택과 맞물린다(`add`, `fadd`, `fadd32`, `cmp_str`): 명령 하나가 하는 일이 작아 dispatch 비중이 크다.

V8 Ignition(2016)은 그 중간이다. 스스로를 register machine이라 부르되, accumulator register가 많은 명령의 암시 입력 · 출력이어서 그만큼 피연산자 필드가 줄어든다. Dalvik은 Cyber와 가장 닮은 외형을 가진다: 명령 단위가 16비트 code unit이고 레지스터 필드 폭이 명령 형식마다 다르다(4 · 8 · 16비트). Cyber는 레지스터 피연산자가 언제나 16비트 한 유닛이라 레지스터 폭에 따른 형식 분화(`move` / `move/from16` / `move/16` 같은)가 없다. 즉치와 주소만 2 ~ 4유닛을 쓴다(4.7절).

### 3.2 값이 슬롯 여러 개를 차지하는 VM

동적 언어 VM에서 슬롯 하나는 tagged value 하나다(Lua 5.0의 `TObject`, 5.1부터 `TValue`는 tagged union이고 64비트 플랫폼에서 16바이트, 0.3의 Cyber는 NaN-boxing 8바이트). 정적 타입 VM은 값의 크기를 컴파일 때 알므로 슬롯 여러 개를 연속으로 쓸 수 있다. JVM의 category 2 값(`long` · `double`이 지역 변수 슬롯 둘)이 먼 선례다. Cyber는 이것을 일반화했다: `type_reg_size(t) = (size + 7) >> 3`(`src/bc_gen.zig:3158`)이고, `str`은 3슬롯, `?int`는 태그와 페이로드로 2슬롯, 필드 두 개짜리 struct는 2슬롯이다. 다중 슬롯 값을 옮기는 명령(`mov_2` ~ `mov_4`, `mov_n`, `load_2w` ~ `load_4w`, `store_*w`)이 따로 있다.

### 3.3 레지스터 할당: 풀지 않는 쪽

register allocation의 고전은 Chaitin의 graph coloring(SIGPLAN Symposium on Compiler Construction, 1982)과 Poletto · Sarkar의 linear scan(ACM TOPLAS 21(5), 1999)이다. 둘 다 물리 레지스터 수가 고정된 네이티브 코드용이고, live range를 계산해 간섭을 피한다. 인터프리터는 레지스터가 사실상 무한하므로(Cyber는 `Reg = u16`, `src/bc_gen.zig:17`) 할당 "문제"가 없다. Lua 5와 Cyber는 지역 변수마다 선언 순서로 고정 슬롯을 주고 식의 임시는 스택처럼 쌓았다 내린다. 이 장의 어디에도 liveness 분석, SSA, coloring은 없다. 그 대가는 6.1절의 실험에서 보이는 `mov` 사슬과, 지역 변수 256개라는 IR 쪽 한계다.

### 3.4 호출 규약과 프레임 겹침

calling convention에서 인자 복사를 없애는 방법이 frame overlap이다. Lua 5.x 구현의 `OP_CALL A B C`는 `R(A)`에 함수, `R(A+1)..`에 인자를 두고 피호출자의 프레임 바닥을 인자 위치로 잡는다(고정 인자 함수의 경우. 5.1 이후의 vararg 함수는 고정 매개변수를 가변 인자 위로 옮겨 복사한다). Lua 5.0 논문은 이것을 "a kind of register window"라 부른다: 인자를 첫 빈 레지스터부터 연속으로 평가하고, 호출 때 그 레지스터들이 피호출자 activation record의 일부가 된다. 이름의 출처는 Berkeley RISC에서 SPARC로 이어진 register window(호출자의 out 레지스터가 피호출자의 in 레지스터가 되는 하드웨어 겹침)다. 반환은 겹치지 않는다: Lua는 `OP_RETURN`에서 결과를 `R(A)..`로 내려 복사한다. Cyber는 같은 구조에 "반환 슬롯도 겹친다"를 더했다: 피호출자의 `%0`이 호출자가 예약한 반환 임시 그 자체다(4.5절). 겹침은 스택이 하나의 연속 배열이어야 성립하고, 연속 배열은 커질 때 옮겨진다. Go는 1.3(2014)에서 segmented stack을 contiguous stack으로 바꾸며 컴파일러가 남긴 stack map으로 스택 안 포인터를 고치게 했다. Cyber는 같은 일을 호출 지점마다 기록한 pointer layout으로 한다(4.10절). Rust는 스택을 옮기지 않으므로 이 문제가 없다.

### 3.5 inline과 superinstruction

명령 하나의 일이 작은 인터프리터에서는 dispatch, 정확히는 dispatch의 indirect branch와 그 misprediction이 실행 시간의 큰 몫을 차지한다(Ertl · Gregg, "The Structure and Performance of Efficient Interpreters", JILP 5, 2003). 그래서 실행 명령 수를 줄이는 기법이 곧 인터프리터 최적화다. 자주 이어지는 명령을 하나로 합치는 기법은 Proebsting("Optimizing an ANSI C Interpreter with Superoperators", POPL 1995)이 superoperator라는 이름으로 내놓았고, superinstruction은 같은 것을 가리키는 Forth · Ertl 계열 문헌의 용어다. 두 계열 모두 프로파일이나 식 트리 빈도에서 합칠 조합을 자동으로 고른다. Cyber의 `add_i16`(상수 로드 + 덧셈), `add_mul_i16`(포인터 인덱싱 `a + i*k`), `and_64`(마스크 상수 로드 + and)는 손으로 고른 소수의 superinstruction이고(앞의 둘은 즉치 피연산자 변종이라고 불러도 된다), 자동 선택은 없다. PEP 659식 quickening(실행 중 명령을 특수화 변종으로 덮어쓰기)도 없다: 타입이 정적이라 특수화할 동적 타입 정보가 없다. 호출 자체를 없애는 inline은 바이트코드 단계에서 한다. Cyber는 inline으로 사라진 프레임을 스택 트레이스에서 되살리기 위해 인라인 구간 표를 둔다. 최적화 컴파일러가 deoptimization과 디버깅을 위해 인라인 프레임 정보를 남기는 것과 같은 발상이다.

### 3.6 표 기반 정리 경로

"zero-cost" 예외 처리는 정상 경로에 명령을 넣지 않고 컴파일러가 만든 표를 예외가 날 때만 읽는다. de Dinechin("C++ Exception Handling for IA-64", USENIX WIESS 2000)이 setjmp/longjmp 기반 방식과 table-driven 방식의 비용을 비교하며 IA-64용 구현을 기술했고, unwind 중 정리 코드가 놓이는 자리를 landing pad라 불렀다. 같은 설계가 Itanium C++ ABI의 exception handling 절(unwind 표, 언어별 personality routine, landing pad)로 명문화되어 지금의 GCC · Clang이 쓴다. Cyber의 `cancel_table`(지점 pc → 패드 pc)은 같은 구조를 fiber 취소에 쓴다. 차이는 셋이다. 예외 객체가 없고, personality routine이 없으며, 사용자 코드가 가로챌 수 없다(소멸자만 돈다). Cyber의 panic은 이 표를 쓰지 않는다: panic은 프레임을 기록만 하고 지역을 해제하지 않는다(`docs/decisions/project_bc_inline.md` 2단계).

### 3.7 이 장에 씌우지 말 것

- linear scan이나 coloring을 암시하지 않는다. SSA도 없다.
- "verifier가 있는 바이트코드"가 아니다. `cl_vm_validate`(`docs/decisions/project_vm_validate.md`)는 세션을 리셋하지 않는 컴파일 검사 API이지 바이트코드 검증기가 아니다(코드 판독: `src/bytecode.zig`의 `RecordOpcodes` · `checkBytecode` 언급은 `builtin.mode == .debug and false`로 꺼진 디버그 장치다).
- "copy-and-patch JIT가 있다"고 쓰지 않는다. upstream의 `src/jit/` 스텐실(Xu · Kjolstad, "Copy-and-Patch Compilation", OOPSLA 2021 방식으로 보이나 의도는 추정)은 동작하지 않는 채로 물려받아 0.4.3에서 지웠다(`b4145397`).

## 4. Cyber의 메커니즘

### 4.1 파이프라인에서의 위치와 `genAll`

```
sema (03장)                 bc_gen.zig                                          vm.c (05장)
Chunk.ir.func_blocks ──▶ genAll ──▶ genChunk ──▶ genFuncBlock / mainBlock ──▶ ByteCodeBuffer.ops (u16[])
                            │                      └ genStmts ─▶ genStmt          + 부가 표
                            │                          └ genExpr (재귀, Cstr를 내리고 GenValue를 받음)
                            ├─ 준비: intrinsic 표시, 전역 슬롯, 함수 id, vtable 예약
                            └─ 마무리: 재배치(call / 전역 주소), vtable 채우기, rt_ready
```

`genAll`(`src/bc_gen.zig:36`)이 유일한 진입점이다.

| 단계 | 위치 | 하는 일 |
|---|---|---|
| 타입 점검 | `:38-82` | 새 타입의 kind를 훑어 `bare`면 `error.Unexpected` |
| intrinsic 등록 | `:84-92` | `str`의 소멸자 · `==` · 복사 함수에 `gen_intrinsic` 표시. 호출 대신 `dtor_str` · `cmp_str` · `copy_str` 한 명령이 된다(`genCallIntrinsic`, `:1646`). 사용자가 `@copy`를 정의하면 `copy_str`을 쓰지 않는다 |
| 청크 준비 | `:94-113` | 명령 버퍼 2048유닛 선할당, `prepareSym` · `prepareFunc`. 실패한 컴파일이 남긴 함수(`carry_funcs`)는 main 청크와 함께 생성 |
| vtable 예약 | `:115-122` | trait 구현마다 vtable 배열 |
| 본문 생성 | `:124-132` | 청크마다 `genChunk` |
| 재배치 | `:134-161` | `call`의 u48 대상, 전역 주소를 `static_pc`로 덮어씀. vtable 채우기 |
| 마무리 | `:186-189` | 새 청크를 `rt_ready`로(검증 API가 처음 로드한 모듈의 초기화와 연결, `project_vm_validate.md`) |

0.5.10부터 이 단계의 입력이 줄었다. core와 표준 모듈은 `Chunk.lazy_bodies`로 표시되어, IR이 함수를 처음 가리킬 때(`call`, `func_ptr`, `release`)나 trait 구현일 때만 sema와 생성 대상이 된다(`docs/decisions/project_startup_compile_cost.md` "한 것"). 실행 확인: `print(1)` 한 줄 프로그램의 `cyber compile` 덤프에는 함수 111개 · 명령 1,660줄, `use os`를 더하면 함수 168개(Linux 169개, `r16.@init` 하나 더) · 명령 2,793줄이 나온다. 결정 문서가 적은 측정은 `print(1)` 10.0 ms → 6.9 ms(M1 Max, 0.4.3은 6.7 ms)다.

`genChunkInner`(`:479`)는 `func_blocks`를 순서대로 돌며 `genFuncBlock` 또는 `mainBlock`을 부르고, 버퍼를 `shrinkAndFree`로 줄인 뒤(`:494`, 세션이 eval마다 청크를 남기므로) 함수의 절대 pc를 확정한다. 버퍼 재할당이 끝난 뒤에야 `ops.items.ptr + pc`가 안정되기 때문이다.

### 4.2 함수와 main이 버퍼에 놓이는 모양

```zig
// src/bc_gen.zig:695-737 (발췌)
const header_pc = c.buf.ops.items.len;
try c.buf.pushOpSlice(.nop32, &.{0, 0});            // 함수 id를 담는 헤더
...
const chk_stk_pc = c.buf.ops.items.len;
try c.buf.func_table.append(c.alloc, chk_stk_pc);
try c.pushFCode(.chk_stk, &.{ 0, 0 }, node);        // 반환 슬롯 수, 프레임 크기: 나중에 채운다
try push_site_ptr_layout(c, chk_stk_pc);            // 매개변수의 포인터 레이아웃
try genStmts(c, stmt.bodyHead);
try gen_cancel_pads(c);                             // 본문 뒤에 cancel pad들
c.buf.ops.items[chk_stk_pc + 1].val = c.cur_proc.ret_size;
c.buf.ops.items[chk_stk_pc + 2].val = c.getMaxUsedRegisters();
if (c.cur_proc.ret_gen_pc) |ret_gen_pc| {            // 제너레이터 힙 프레임 크기도 같은 값으로
    c.buf.ops.items[ret_gen_pc + 3].val = stack_size;
}
```

- `nop32` 헤더는 함수 진입 바로 앞의 함수 id다. 덤프와 디버그 정보가 이것으로 함수를 찾는다.
- `chk_stk`의 프레임 크기는 본문을 다 만든 뒤의 `max_regs`다. 단일 패스라 자리만 잡고 나중에 채운다.
- 본문 뒤에 cancel pad가 이어진다(4.9절). 그래서 함수의 "끝"은 마지막 `ret`이 아니라 마지막 패드다.

main은 다르다(`mainBlock`, `:661`). 헤더도 `chk_stk`도 패드도 없고, `reserveMainRegs`(`:3271`)가 슬롯 `%0` 하나를 예약해 지역이 `%1`부터다. `mainStackSize`는 `popProc` 앞에서 읽는다(`:676-679`). 0.4.2 시절에는 뒤에서 읽어 safe 빌드가 pop한 자리에 채운 `0xAAAA`(43690슬롯)를 main 스택 크기로 썼다. 0.4.3(`07e66fad`, 2026-11-04)에서 고쳤다.

### 4.3 레지스터 배정: `reg_end` 하나

함수 프레임의 슬롯 지도는 `reserveFuncSlots`(`:2878`)가 정한다.

```
[ret 0..r-1] [callinfo] [ret_pc] [ret_fp] [callee] [params...] [locals... temps...]
 %0           %r         %r+1     %r+2     %r+3     %r+4 ..
```

배정에 쓰는 함수는 셋이다.

```zig
// src/bc_gen.zig:2919-2933
fn reserve_reg(c: *Chunk, local_t: *cy.Type) !Reg {
    const reg = c.cur_proc.reg_end;
    const reg_size = type_reg_size(local_t);
    try c.buf.ptr_layout_builder.resize(c.alloc, reg + reg_size);
    c.cur_proc.reg_end += @intCast(reg_size);
    if (c.cur_proc.reg_end > c.cur_proc.max_regs) {
        c.cur_proc.max_regs = c.cur_proc.reg_end;
    }
    @memset(c.buf.ptr_layout_builder.items[reg..reg + reg_size], .{});
    c.cur_proc.num_ptr_locals += mark_stack_ptr_regs(c, local_t, reg, .{});
    return reg;
}
```

- `reserve_reg`는 다음 슬롯을 주고 `reg_end`를 타입 크기만큼 올린다. 같은 자리에서 그 타입의 어느 슬롯이 스택 포인터를 담을 수 있는지를 `ptr_layout_builder`에 표시한다(4.10절). 즉 레지스터 배정과 포인터 지도 작성이 한 함수다.
- `pop_regs`(`:4398`)는 `reg_end`를 되돌리며 표시도 함께 지운다.
- `reserve_local`(`:2905`)은 `reserve_reg` 후 `bc_local_map`(IR local id → `LocalSlot`)에 추가한다. IR local id가 곧 맵 인덱스라서 선언 순서가 깨지면 assert가 잡는다. 평가 순서 구현(`project_eval_order.md`)이 "문장을 뒤에서 앞으로 옮기는" 방법을 쓰지 못한 이유가 이 검사다.

#### `Cstr`와 `GenValue`: 목적지를 내리고 위치를 올린다

모든 `gen_*`는 `(식, Cstr)`를 받아 `GenValue`를 돌려준다(`Cstr` `:4323`, `GenValue` `:3892`).

| `Cstr` | 뜻 | 쓰는 곳 |
|---|---|---|
| `simple`(`localOrTemp()`) | 어디든 좋다. 이미 레지스터에 있으면 그 자리를 알려 달라 | 연산 피연산자, 조건식 |
| `localReg(r)` | 지역 r에 써라 | 대입, 반환 `toLocal(0)` |
| `localReg(r)` + `fresh` | 선언 중인 지역 r에 써라. 초기화식이 r을 이름할 수 없다 | `gen_declare_local`(`:3168`) |
| `tempReg(r)` | 방금 예약한 임시 r에 써라 | 호출 인자 |
| `discard` | 값이 필요 없다 | 식문 |
| `captured` | 클로저 캡처 쓰기 | `gen_set_captured` |

`GenValue.local`은 "남의 슬롯을 읽기 전용으로 borrow하게 해 준다", `temp`는 "새로 예약한 임시이니 다 쓰면 반납하라"다. `pop_temp_value`(`:4392`)는 `temp`만 반납한다.

`genBinOp2`(`:2628`)가 전형이다: (1) 목적지를 먼저 고르고(`selectReg`, `:4276`), (2) 피연산자는 `simple`로 생성해 지역이면 명령 없이 그 슬롯을 받고, (3) 명령 하나를 내고, (4) 임시를 거꾸로 반납한다. 이것은 destination-driven code generation(Dybvig · Hieb · Butler, Indiana University TR 302, 1990: 식의 코드를 생성할 때 결과가 놓일 자리를 위에서 아래로 내려 주는 단일 패스 기법, Chez Scheme에서 쓰였다)의 data destination 절반이다: `x = a + b`는 임시를 거쳐 `mov`하지 않고 `%x`에 바로 쓴다. 목적지를 피연산자보다 먼저 예약하므로 결과는 가장 낮은 임시에 놓이고, 식 하나가 끝나면 `reg_end`가 결과 바로 위로 돌아온다. 6.1절의 `%6`이 두 번 다른 용도로 쓰이는 것이 이 스택식 재사용이다.

`fresh`(0.4.3, `project_bc_inline.md` "선언 지역 목적지")는 이 틀 안에서 aliasing을 다루는 장치다. `p = Pt{x=p.y, y=p.x}`처럼 목적지 지역을 초기화식이 읽을 수 있으면 필드를 목적지에 바로 쓰면 안 된다. 선언 중인 지역은 초기화식이 이름할 수 없음을 sema가 보장하므로(선언 앞 사용 금지, 가리는 바깥 지역은 다른 레지스터) 직접 쓴다. 일반적인 destination propagation은 원본과 목적지의 live range가 겹치지 않고 주소가 잡히지 않았다는 증명을 요구한다(rustc의 MIR `DestinationPropagation` pass가 그 조건을 dataflow로 확인한다). 여기서는 scoping 규칙 하나가 그 증명을 대신하고, 그래서 선언에만 적용된다.

### 4.4 값이 슬롯 여러 개일 때와 레지스터 안의 레코드

레지스터에 있는 struct의 필드는 0.4.2까지 항상 `addr`(슬롯의 스택 주소를 얻는 명령) + `load_*`(바이트 오프셋)로 읽었다. 0.4.3(`project_bc_register_fields.md`)부터 생성기는 레코드가 지역 레지스터에 있고 필드가 8바이트 정렬 · 8의 배수 크기면 레지스터 `base + offset/8`을 직접 쓴다(`local_field_reg`, `:1023`). 1 · 2 · 4바이트 필드(`bool` 등)는 레지스터 위쪽 바이트가 정의되지 않으므로 메모리 경로로 남는다. 6.8절이 두 경로를 한 프로그램에서 보여 준다.

좁은 정수(`i8` ~ `i32`)도 슬롯 하나를 통째로 쓰고 위쪽 비트는 정의되지 않는다. `gen_trunc`(`:1444`)는 명령을 내지 않고, 폭이 중요한 소비 지점에서 확장한다: 비교(`genCompare`), 나눗셈 · 나머지 · 논리 시프트(`gen_width_binop`, `:2641`), 산술 시프트(`asr`의 `bits` 피연산자), 그리고 0.5.0부터는 overflow 검사 명령 자신(`bits` 피연산자로 `sextBits` 후 검사, 4.6절). 이것은 "정규화는 생산자가 아니라 소비자가" 하는 규약이다. Wasm은 `i32`를 별도 타입으로 두어 이 문제가 없고, LLVM IR은 `i32`가 원래 32비트라 레지스터 위쪽은 백엔드의 일이다.

### 4.5 호출 규약: 호출자의 임시 영역이 피호출자의 프레임이 된다

```
 호출자 (fp = F)                                 피호출자 (chk_stk 이후 fp' = F + b - r)
 F[b-r..b-1]  반환 슬롯 (beginCall이 예약)  ═▶  fp'[0..r-1]   %0.. 반환 슬롯
 F[b+0]       callinfo     (CALL이 씀)      ═▶  fp'[r+0]
 F[b+1]       반환 pc      (CALL이 씀)      ═▶  fp'[r+1]
 F[b+2]       호출자 fp    (CALL이 씀)      ═▶  fp'[r+2]
 F[b+3]       callee 슬롯 (클로저 · trait)  ═▶  fp'[r+3]
 F[b+4..]     인자                          ═▶  fp'[r+4..]  매개변수
                                                 fp'[...]      지역 · 임시
```

세 주체가 나눠 한다.

1. 호출자의 생성기(`beginCall` `:3294` ~ `endCall` `:3382`): 반환 슬롯과 호출 정보 슬롯 4개를 예약하고, 인자를 `F[b+4..]`에 바로 계산한다(`Cstr.toTemp`).
2. `CALL`(`src/vm.c:996`): `CHECKPOINT()` 후 fp를 `base`로 옮기고 callinfo · 반환 pc · 호출자 fp 셋을 쓴 뒤 u48 주소로 뛴다.
3. 피호출자의 첫 명령 `CHK_STK`(`src/vm.c:981`): fp를 `ret_size`만큼 당겨 반환 슬롯이 프레임 맨 앞(`%0`)이 되게 하고, `stack + frame_size >= stack_end`면 `RES_STACK_OVERFLOW`로 빠진다. Zig 쪽이 스택을 키운 뒤 같은 `chk_stk`를 다시 실행한다. 반환 슬롯은 0으로 채우지 않는다(`a = foo(&a)`에서 인자가 그 슬롯을 읽을 수 있다는 주석, `src/vm.c:987-988`). 6.4절의 `dump_frame`이 `%0`에 남은 쓰레기 값을 보여 준다.

반환은 복귀 정보만 읽는다. `RET_0`은 `stack[1]` · `stack[2]`, `RET`는 `stack[2]` · `stack[3]`, `RET_N n`은 `stack[n+1]` · `stack[n+2]`(`src/vm.c:1068-1086`). 값은 이미 `%0..`에 있다.

`beginCall`의 최적화(`:3304`)는 목적지가 마침 레지스터 스택의 맨 위(`reg_end - ret_size`)이고 0번이 아니면 그 슬롯을 반환 슬롯으로 쓴다. `x := tri(10)`이 그렇다: 지역 `x`를 막 예약한 직후라 `call: %1 = tri(%6..%7)`에서 `%1`이 곧 `x`다(6.2절). 아니면 새 임시를 예약하고 `endCall`이 `push_mov`를 낸다.

callinfo는 `retFlag | (call_inst_off << 1) | (stack_size << 8)`이다(`src/vm.h:106`). `CALL`은 `CALL_INST_LEN`(5, `src/vm.h:140`)을 넣으므로 6.4절의 `info=10`은 `5 << 1`이다. 스택을 거슬러 올라갈 때 `반환 pc - 5`로 호출 명령 자신의 pc를 복원하고, 그 pc로 디버그 심볼 · 포인터 레이아웃 · cancel 패드를 찾는다. 즉 호출 명령의 pc가 모든 부가 표의 공통 키다.

#### 호출 명령

| 명령 | 길이 | 대상이 정해지는 때 | 쓰임 |
|---|---|---|---|
| `call base, u48` | 5 | 컴파일 때(재배치) | 사용자 함수 |
| `call_host base, u48` | 5 | 컴파일 때(호스트 함수 포인터) 또는 런타임 재배치(extern) | `#[bind]` 호스트 함수, extern, extern 함수 포인터 |
| `call_ptr base` | 2 | 실행 때. callee 슬롯(`base+3`)이 주소, 최상위 비트가 1이면 호스트 | `fn` 포인터 값 |
| `call_union base` | 2 | 실행 때. callee 슬롯이 힙 `Func` 객체 | `Func[Fn]`, 클로저 |
| `call_trait base, idx` | 3 | 실행 때. callee 슬롯이 vtable id, 인자 0이 구현체 | `Dyn[Trait]` 메서드 |

`CALL_HOST`(`src/vm.c:1008`)는 VM 프레임 모양을 흉내 낸다. `stack[base..base+2]`에 호스트 callinfo · pc · fp를 쓰고 `t->c.pc = NULL`로 둔 뒤 C 함수를 부른다. 호스트가 `RET_AWAIT`를 돌려주면 eval 전체를 멈추고(같은 명령을 재실행해 재개), `RET_FIBER_AWAIT`면 현재 fiber만 내려놓는다. 이 두 갈래가 07장의 colorless await를 VM 명령 하나로 구현하는 자리다.

0.5.7부터 `call_host` 뒤에 `chk_err_set`(6유닛)이 붙을 수 있다(`push_chk_err_set`, `:1767`). 닫힌 error set을 돌려주는 `#[bind]` 함수는 호스트가 집합 밖 이름을 낼 수 있으므로, 결과의 tag가 오류일 때만 `zCheckErrSet`으로 이름을 확인하고 밖이면 panic한다(`src/vm.c:2005`). Zig처럼 error set은 정적 정보뿐이라는 원칙(02장)에서, 신뢰 경계인 FFI에만 런타임 검사를 둔 것이다. 함수 값 · vtable · 결과를 버리는 호출은 검사하지 않는다(`project_error_sets.md`, 코드 판독). 2026-12-01 점검 기록대로 std · core에는 닫힌 집합을 돌려주는 `#[bind]`가 없어 CLI만으로는 이 명령을 덤프에서 볼 수 없다(임베딩 호스트가 그런 함수를 등록해야 한다).

### 4.6 정수 overflow 검사 명령 (0.5.0)

0.5.0(`b38209a3`, 2026-11-26, `project_int_overflow.md`)은 부호 있는 정수의 `+ - * **`, 단항 `-`, `/`가 타입에 들어가지 않으면 'Integer overflow.' panic이 되게 했다. 바이트코드 쪽 결정은 세 가지다.

1. 검사 명령을 따로 둔다: `add_ovf` · `sub_ovf` · `mul_ovf`(d, a, b, bits, 5유닛), `add_i16_ovf`(d, a, imm, bits, 5유닛), `neg_ovf`(d, a, bits, 4유닛). `idiv`에는 `bits`를 더했다(`min / -1`). 감기는 `add` · `sub` · `mul` · `neg`는 그대로 남아 raw 정수(`r64` 등)와 주소 계산이 쓴다.
2. 고르는 기준은 IR 노드의 타입이다. `ovfBits`(`:2532`)가 `.int` 종류면 폭을 돌려주고, `gen_int_ovf`(`:2538`) · `gen_neg`(`:2549`) · `gen_add`(`:2578`)가 검사 명령을 고른다. `add_mul_i16`은 오른쪽이 부호 없는 `.mul`인 주소 계산(`semaMadd`, 인덱스 주소)만 받는다. 사용자 코드의 `i * k`는 `.imul`이라 검사 쪽으로 간다.
3. VM은 폭 하나로 모든 부호 있는 정수를 다룬다(`INT_OVF_BINOP`, `src/vm.c:341`): 피연산자를 `bits`에서 부호 확장하고(`sextBits`, `:301`) `__builtin_*_overflow` 후 `fitsBits`(`:308`)로 폭을 다시 검사한다. 그래서 `i32`의 덧셈도 같은 `add_ovf`이고 덤프에 `i32`가 찍힌다(6.3절).

상수 접기(`fold_const_int`, `src/sema_expr.zig:2765`)는 넘치는 `int` 식을 접지 않고 남겨 런타임 명령이 panic하게 한다. 비용은 결정 문서가 적은 대로 `s += 1` 한 문장이 4유닛(`add_i16`)에서 5유닛(`add_i16_ovf`)이 된 것과, 분기 하나다. Rust는 release 프로필의 기본값이 `overflow-checks = false`라 감기고(dev는 panic), Swift는 `-Ounchecked`가 아니면 늘 trap하며, Zig는 Debug · ReleaseSafe에서만 검사한다(ReleaseFast · ReleaseSmall은 undefined behavior). Nim은 `--overflowChecks` 스위치이고 `-d:danger`가 모든 런타임 검사를 끈다. Cyber는 빌드 모드가 하나라 늘 켠다.

`x - 1`에는 즉치형이 없다. `gen_add`만 `add_i16(_ovf)`를 고르고 `sub`는 `const_16s` + `sub_ovf` 두 명령이다(6.3절, 실행 확인). 음수 상수도 `const_16s`가 0..32767만 받으므로(`genConstInt`, `:3964`) `-1`은 6유닛 `const_64`다.

### 4.7 제어 흐름, 점프, 재배치

명령 단위는 `Inst = packed struct { val: u16 }`(`src/bytecode.zig:820`)이고 하위 바이트가 opcode다. 상위 바이트의 `0x100`은 "목적지가 임시"라는 힌트(`initOpCode2`)인데 읽는 곳이 없다(코드 판독: `temp_dst()` 호출처 없음). JIT를 지운 뒤 남은 흔적이다.

피연산자 폭은 VM의 읽기 매크로가 정한다(`src/vm.c:473-475`).

| 폭 | 유닛 | 쓰는 명령 |
|---|---|---|
| u16 | 1 | 레지스터, 즉치 i16, 점프 오프셋, 메모리 오프셋 |
| u32 | 2 | `const_32`, `nop32` |
| u48 | 3 | `call`, `call_host`, `fn_vm`, `fn_host`, `closure`의 주소, `chk_err_set`의 `*Func` |
| u64 | 4 | `const_64`, `const_str`(포인터 48비트 + 길이 16비트), `and_64`, `nops` |

점프 오프셋은 점프 명령 자신의 pc 기준이다. `jump`는 부호 있는 i16이고 오프셋이 0 이하이면 `CHECKPOINT()`(인터럽트 플래그와 fuel 감소)를 실행한다(`src/vm.c:935`). `jump_f` · `jump_t`는 부호 없는 u16이라 앞으로만 간다. 그래서 모든 루프의 back edge와 모든 `call`이 safepoint(GC 런타임에서 온 용어: 실행 중인 코드가 런타임의 요청을 확인하고 멈출 수 있는 지점)다. 0.4.3 전에는 `JUMP_T`가 쓰이지 않아 거꾸로(거짓이면 점프) 구현되어 있었고, `if !x` 최적화가 처음 쓰면서 고쳤다(`project_bc_register_fields.md` "함정").

빈 점프를 먼저 내고 목적지가 정해지면 패치한다(`pushEmptyJump` `src/chunk.zig:686`, `patchJumpToCurPc` `:692`). `break` · `continue`는 IR의 `block_offset`으로 대상 블록을 정하고 `blockJumpStack`에 쌓였다가 블록 끝(`patchBreaks` `:704`, `patchForBlockJumps` `:729`)에서 고쳐진다. 인라인 중에는 callee 기준 블록 깊이에 `InlineCtx.block_base`를 더한다. 0.4.4(`8560b025`, F-09)부터 모든 패치가 `checkJump`(`:654`)를 거쳐 'Function body too large. A jump can span at most 32767 bytecode slots. Move part of the body into another function.' 컴파일 오류를 낸다. 전에는 Zig `@intCast` panic이거나, 32768 ~ 65535 슬롯의 앞 `jump`를 VM이 음수로 읽어 세그폴트였다.

`call`의 대상 주소는 생성 시점에 모른다(상호 재귀, 다른 청크). `pushCall`(`:3995`)이 `Relocation{.func, pc, func}`을 남기고 u48을 0으로 두면, 모든 청크 생성 뒤 `genAll`이 `static_pc`를 써 넣는다(`:134-161`). extern 함수와 extern 함수 포인터 디스패처는 `rt_relocations`로 런타임에 채운다.

정수 상수는 명령 안 즉치이고 상수 풀이 없다(0.4.3 `7a7ee183`에서 쓰이지 않던 풀을 지웠다, F-61). 문자열 리터럴은 `getOrPushConstString`(`src/bytecode.zig:129`)이 내용으로 중복을 없앤 0 종료 복사본을 만들고, `pushConstString`(`src/bc_gen.zig:1575`)이 포인터 하위 48비트와 길이 16비트를 u64 하나에 합쳐 `const_str`에 넣는다. VM은 `buf = NULL`인 정적 `String`을 만든다(소유 버퍼가 없어 해제할 것이 없다). 길이가 16비트이므로 0.4.4(`10f8290b`, F-24)부터 65535바이트를 넘는 리터럴은 'String literal too long. ...' 컴파일 오류다(6.9절).

### 4.8 ownership 해제의 삽입 결과

무엇을 언제 해제하는지는 sema가 정하고(06장), 생성기는 IR의 `release` 문과 `@destruct` 호출을 명령으로 바꾼다.

- 힙 박스(`^T`): `pushRelease`(`:3924`)가 `release reg, off`(또는 `release_opt`)를 내고, 바로 뒤에 `mov` + `call @deinitObject[T]`를 둔다. `RELEASE`(`src/vm.c:955`)는 rc를 줄여 0이 아니면 `off`만큼 건너뛰어 소멸자 호출을 생략한다. 덤프의 `release: %6.rc -= 1; jmp 11`이 그것이다(6.5절). 분기 하나와 호출 하나가 정상 경로에 남는다.
- 값 타입 지역: `addr` + `call core.@destruct[T]`. `str`은 intrinsic이라 `addr` + `dtor_str` 한 쌍이다.
- 소멸자 안: 0.5.8의 alias exclusivity(06장)가 `@destruct[Res]` 안에 `@borrow_push` · `@borrow_pop` 호스트 호출을 넣는다(6.5절 덤프, 실행 확인). 사용자 `@deinit`이 borrow한 값을 다른 경로로 수정하지 못하게 하는 런타임 표 검사다.

인라인 규칙 하나가 해제 코드와 얽힌다. `never`를 돌려주는 호출로 끝나는 블록(오류 경로)은 `genStmts`(`:386`)가 `cold_depth`를 올려 그 안의 호출을 인라인하지 않는다(`stmts_end_in_never`, `:401`). 0.4.3 측정에서 펼쳐진 바이트코드의 69%가 `panic` 바로 뒤의 실행되지 않는 `@destruct`였기 때문이다(`project_bc_inline.md` 4 · 5단계).

### 4.9 cancel pad: 정상 경로에 명령을 더하지 않는 취소

fiber가 `suspend` · `await` · 호출 중에 멈춰 있을 때 `Fiber.cancel()`은 나머지 코드를 실행하지 않고 지역만 정리해야 한다(0.4.9, `project_coroutines.md` "취소 구현"). 구현은 표 기반이다.

1. sema(`semaCancelPad`, `src/sema_call.zig:741`)가 호출 · `suspend_` · `await_` IR 노드마다 정리 블록(그 지점에 살아 있는 지역의 소멸 + `ret`)을 만든다. 식 중간의 소유 임시는 `seq_pending`이 지역으로 끌어올린다. 덮지 못한 식 모양의 임시는 취소 때 누수된다(이중 해제는 아니다).
2. 생성기는 지점마다 `push_cancel_site`(`:4039`)로 `bc_local_map` 사본, `reg_end`, 포인터 레이아웃 사본, 인라인 사슬(지점의 패드 + 바깥 인라인 호출들의 패드)을 적는다. main은 패드를 만들지 않는다.
3. 함수 본문 뒤 `gen_cancel_pads`(`:4101`)가 그 상태를 되살려 패드를 생성하고, `cancel_table`에 `{지점 pc, 패드 pc}`를 넣는다. 상태가 같은 연속 지점은 패드를 공유한다(`cancel_sites_share_pad`, `:4089`). 패드 안의 호출은 인라인하지 않는다(`cold_depth` 증가).
4. 런타임 `Thread.unwindFiber`(`src/thread.zig:635`)가 멈춘 fiber의 프레임을 위에서부터 걸으며 각 프레임의 반환 주소(`base[1]`)와 `Fiber.pc`를 패드로 바꾸고 한 번 resume한다. 패드들이 차례로 돌아 `FIBER_END`에 닿는다.

지점 pc는 명령 종류마다 다르다: 호출은 호출 명령의 pc, `suspend`는 다음 명령(`Fiber.pc`가 그것), `await`는 명령 자신(재개 때 재실행). 덤프에서 함수 끝에 `ret`이 여러 번 나오는 이유가 이것이다. `print[int]`의 `ret_0` 넷은 본문의 반환 하나와, 호출 지점 셋(`int_fmt`, `prints_` 둘)의 빈 패드 셋이다. 6.5절의 `work`는 본문 118유닛 뒤에 패드 6개 93유닛이 붙는다(실행 확인). 정상 실행 경로의 명령 수는 그대로이고, 비용은 코드 크기와 컴파일 시간으로 옮겨 갔다. 결정 문서는 `semaCancelPad`가 `use os` + `print(1)` 컴파일의 약 1.1 ms라고 적는다(`project_startup_compile_cost.md`).

C++ landing pad와의 차이는 3.6절에 적었다. 하나 더: 패드는 지점의 레지스터 상태를 그대로 쓰므로 패드 하나는 지점 하나의 "정적 스냅숏"이다. 소멸자가 다시 멈추는 경우(`@deinit` 안의 `suspend`)를 위해 패드 안의 호출 지점은 `keep`으로 표에 붙고, 소멸 루틴 사슬은 패드 대신 `PcCancelPad.keep`을 받아 끝까지 돈다(`project_coroutines.md` "`@deinit` 안의 취소", 코드 판독).

### 4.10 스택 이동과 pointer layout

borrow(`&x`)와 `[&]T`는 스택 주소다. VM 스택은 `Value[]` 하나이고 `growStackAuto`(`src/thread.zig:1368`)가 1.5배로 키우며, 제자리 `resize`가 실패하면 새 배열로 복사한다(`growStackPrecise`, `:1449`). 그러면 슬롯 안의 스택 주소를 모두 고쳐야 한다.

- 기록: `reserve_reg`가 타입별로 포인터를 담을 수 있는 슬롯을 `PtrSlot`(`src/bytecode.zig`, 64비트 packed struct)로 표시하고, 호출 · `gen_next` · `gen_end` · `suspend` 다음 · `await` · 함수 진입 · 패드 시작마다 `push_site_ptr_layout`(`:4179`)이 중복 제거된 레이아웃 id를 `ptr_table`에 남긴다. 태그 있는 option · result · choice 안의 슬롯은 "몇 슬롯 앞의 태그가 이 집합일 때만 포인터"라는 조건을 최대 두 개 담는다.
- 보정: `growStackPrecise`가 프레임을 거슬러 올라가며 각 프레임의 지점 pc로 레이아웃을 찾아 `patch_frame_ptrs`(`:162`)를 부른다. 표시된 슬롯이라도 값이 옛 스택 범위 안일 때만 고친다(`patch_addr`). 표시는 "포인터일 수 있음"이고 범위 검사가 마지막 판정이다.

Go의 `copystack`도 같은 두 단계다: 프레임마다 컴파일러가 남긴 pointer bitmap(stack map)을 읽고(`adjustframe`), 표시된 슬롯의 값이 옛 스택 범위 `[old.lo, old.hi)` 안일 때만 delta를 더한다(`adjustpointer`, `runtime/stack.go`). 차이는 지도의 정밀도다. Go의 stack map은 safepoint별 liveness를 반영해 죽은 슬롯을 빼고, Cyber의 레이아웃은 `reg_end` 아래의 모든 슬롯을 타입만으로 표시한다. 정수가 우연히 옛 스택 범위의 값을 가지면서 포인터 표시 슬롯에 있으면 잘못 고쳐진다. 표시는 포인터 타입 슬롯에만 붙으므로 그 경우는 "설정하지 않은 포인터 필드"나 "조건이 넘쳐 빠진 태그 검사" 정도다(코드 판독, 재현하지 않음).

이 장치는 여러 번 샜다. 0.4.4(`c94f1569`, F-10)에서 main 프레임과 `call_ptr` · `call_union` · `call_trait` 지점이 빠져 있던 것을 고쳤고, 0.4.13(F-156 ~ F-159)에서 wasm32의 4바이트 포인터, 절반마다 다른 case, 패드 시작의 레이아웃을 채웠다(`project_stack_ptr_patch.md`). 6.6절이 그 회귀 테스트와 같은 프로그램을 돌린다.

### 4.11 inline

`gen_call`(`:1710`)은 다음 조건이면 `call` 대신 callee의 IR을 호출자 proc 안에서 생성한다(`gen_inline_call`, `:2142`).

- 오류 경로가 아니다(`cold_depth == 0`), `reg_end < 160`(`inline_max_reg_end`, `:1848`).
- `can_inline`(`:1926`): 사용자 함수, 제너레이터 · extern 아님, `-> never` 아님, 매개변수 8개 이하, 허용 문장 · 식만, IR 노드 40개 이하(`#[inline]`이면 120). 결과와 노드 수는 함수에 캐시한다.
- `inline_cost_fits`(`:1881`): 본문이 16노드를 넘으면 루프 안 지점, 루프에서 불리는 함수(`bc_hot`) 안의 지점, `#[inline]`, 자기 호출일 때만. 중첩 깊이 3, 바깥 인라인 하나 아래 누적 160노드, 같은 함수 재진입 금지(재귀는 한 단계만 펼침). 그리고 cancel 사슬이 섞이지 않을 것(`inline_keeps_cancel`, `:1869`).

`gen_inline_call`은 반환 목적지가 레지스터면 그곳에 바로 쓰고, 인자를 새 임시에 평가해 callee 매개변수 local id를 그 임시에 묶는다(`inline_local_base`). 인자가 `&지역`이고 본문이 그 매개변수에 대입하거나 주소를 잡지 않으면(`bc_param_pinned`) 임시 없이 매개변수를 그 지역의 레지스터에 직접 묶는다(`LocalSlot.kind = .addr_of`). 그래서 인라인된 `self.x`가 `addr` + `load` 없이 레지스터 읽기가 된다(6.8절의 `sum(&q)`). `return`은 본문 끝으로 가는 `jump`가 된다.

스택 트레이스는 바뀌지 않는다. 인라인마다 `funcs_debug`에 callee 항목을 더하고, 본문의 디버그 심볼을 callee 프레임과 callee 소스 위치로 기록하며, `inline_sites`에 `{start, end, call_loc, caller_frame, parent}`를 남긴다. `allocStackTrace`(`src/debug.zig:690`)는 VM 프레임의 pc가 인라인 구간 안이면 `getInlineSite`(`:725`)로 가장 안쪽 구간을 찾아 부모 사슬을 따라 프레임을 펼친다. 6.7절에서 `idiv`가 main에 들어 있어도 트레이스는 `div` · `outer` · `main` 세 프레임이다.

측정(`project_bc_inline.md`, ReleaseSafe, hyperfine): 2단계까지 for −7.6%, fib −13%. 레지스터 필드와 `&지역` 묶기로 for 50.3 → 39.1 ms. 호출 지점 규칙 없이 인라인하면 전체 바이트코드가 +133%였고 규칙 A · B · C로 +27%로 묶었다.

### 4.12 명령 집합: 0.4.2의 132개에서 0.5.10의 144개로

`bytecode.zig`의 단위 테스트가 개수를 고정한다(`src/bytecode.zig:1274`, 144). 0.4.2(`b40531a1`) 대비 차이는 다음과 같다(실행 확인: 두 커밋의 `OpCode` enum 비교).

| 변화 | 명령 | 커밋 · 릴리스 | 근거 |
|---|---|---|---|
| 삭제 | `enter_jit` | `b4145397`, 0.4.3 | JIT 잔재 삭제(F-61) |
| 추가 | `and_64` | `132d5504`, 0.4.3 | `Array.cap()` 마스크를 const + and 두 dispatch에서 하나로 |
| 추가 | `asr` | `c1485c82`, 0.4.5 | `Int.asr`를 VM에서, 폭 인자로 부호 확장(F-83) |
| 추가 | `fiber_resume`, `suspend_op`, `fiber_end` | `f380f08e`, 0.4.7 | stackful fiber |
| 추가 | `u2f`, `u2f32` | `ec426a11`, 0.4.9 | `r64` ↔ float를 부호 없는 값으로 |
| 추가 | `add_ovf`, `sub_ovf`, `mul_ovf`, `add_i16_ovf`, `neg_ovf` | `b38209a3`, 0.5.0 | 부호 있는 정수 overflow panic |
| 추가 | `chk_err_set` | `24dfa159`, 0.5.7 | `#[bind]` 함수의 error set 검사 |

명령 길이는 1유닛(`ret_0`, `ret`, `end`, `suspend_op`, `fiber_end`, `trap`)부터 `closure`의 7+n유닛까지다(`getInstLenAt`, `:907`). VM의 각 `CASE`는 `pc += N`을 하드코딩하므로 두 곳이 어긋나면 안 되고, Trace 빌드만 푸시 때 인자 수를 검사한다. opcode 번호는 `src/vm.h`의 C enum에서 오고 `jumpTable`(computed goto)은 위치로 인덱싱된다. `STATIC_ASSERT`(`src/vm.c:656`)는 개수만 검사하므로 enum과 `JENTRY`를 같은 위치에 넣는 것이 규칙이다.

stackful fiber 명령은 스택 자체를 바꾼다. `FIBER_RESUME`(`src/vm.c:1569`)은 호출자의 pc · fp · 스택 범위를 fiber에 저장하고 `t->c.stack_ptr`을 fiber의 스택으로 바꾼다. `SUSPEND`(`:1610`)는 `Fiber.pc = pc + 1`로 두고 되돌린다. 호스트 호출 너머(`host_depth`가 다를 때)에서는 'Cannot suspend across a host call.' panic이다: C 프레임은 멈출 수 없다. stackless generator 명령은 프레임을 힙과 소비자 스택 사이에서 복사한다. `RET_GEN`(`:1461`)이 첫 호출에서 `Generator`를 만들고 돌아가며, `GEN_NEXT`(`:1501`)는 힙 프레임을 소비자 스택의 `base + 4`로 `memcpy`하고 `resume_pc`로 뛴다(이때 `CHK_STK`를 건너뛰므로 스택 여유를 직접 검사한다). `RET_Y`(`:1479`)는 프레임을 힙으로 되돌려 쓴다. 제너레이터의 힙 프레임 크기는 `ret_gen`의 피연산자이고, 본문을 다 만든 뒤 `max_regs`로 패치된다(4.2절). 이 패치가 없던 시절 `yield`를 넘는 지역이 잘렸다(0.4.3, `project_coroutines.md` "제너레이터 프레임 보존 수정").

### 4.13 부가 표

| 표 | 내용 | 채우는 곳 | 쓰는 곳 |
|---|---|---|---|
| `debugTable` | `DebugSym{pc, loc, frameLoc, file}` 16바이트, pc 순 | `pushFailableDebugSym`(`src/chunk.zig:915`). 실패할 수 있는 명령(`pushFCode*`)만, Trace 빌드는 전부 | panic의 pc → 소스 |
| `funcs_debug` | 함수 · 이름 · 소스 청크 | `pushProc`, 인라인마다 | `frameLoc` 인덱스 |
| `func_table` | 각 함수 `chk_stk`의 pc | `genFuncBlock` | pc → `ret_size` · 프레임 크기(`get_pc_func_metadata`, `src/debug.zig:46`) |
| `ptr_table`, `ptr_layouts` | 지점 pc → 포인터 레이아웃 id | `push_site_ptr_layout` | 스택 이동 보정(4.10절) |
| `cancel_table` | 지점 pc → 패드 pc 또는 `keep` | `gen_cancel_pads` | fiber 취소(4.9절) |
| `inline_sites` | 인라인 구간과 부모 | `gen_inline_call` | 트레이스 펼치기(4.11절) |
| `markers` | pc → 함수 | `genFuncBlock` | 덤프의 `--N` 줄 |

정상 경로의 비용과 이 표들의 관계가 이 백엔드의 설계 원리다. 표는 모두 pc로 찾고, 호출 명령의 pc가 공통 키이며(callinfo의 `call_inst_off`가 그 복원을 가능하게 한다), 정상 실행은 표를 읽지 않는다.

## 5. 소스 읽기 지도

1. `src/bytecode.zig:1089` `OpCode`와 4.12절 표를 나란히 본다. 길이는 `:907` `getInstLenAt`, 덤프는 `:235` `write_inst`.
2. `src/vm.c`의 `CASE`가 의미의 정답이다: `CHK_STK` `:981`, `CALL` `:996`, `CALL_HOST` `:1008`, `RET*` `:1068-1086`, `JUMP_F` `:919`, `JUMP` `:935`, `Release` `:955`, `IDIV` `:1795`, `AddOvf` `:1858`, `AddI16Ovf` `:1867`, `GEN_NEXT` `:1501`, `FIBER_RESUME` `:1569`, `SUSPEND` `:1610`, `CHK_ERR_SET` `:2005`. 매크로 `CHECKPOINT` `:393`, `INT_OVF_BINOP` `:341`.
3. `src/bc_gen.zig:36` `genAll` → `:377` `genChunk` → `:479` `genChunkInner` → `:661` `mainBlock` · `:685` `genFuncBlock`.
4. `:415` `genStmt`, `:528` `genExpr`의 `switch`. IR 코드별 `gen_*`.
5. 배정: `:2878` `reserveFuncSlots`, `:2905` `reserve_local`, `:2919` `reserve_reg`, `:4276` `selectReg`, `:4323` `Cstr`, `:4398` `pop_regs`. 전형은 `:2628` `genBinOp2`.
6. 호출: `:1710` `gen_call`, `:3294` `beginCall`, `:3382` `endCall`, `:3995` `pushCall`, `:2307` `gen_call_ptr`, `:2277` `gen_call_union`, `:1623` `gen_call_trait`.
7. overflow: `:2532-2611`(`ovfBits`, `gen_int_ovf`, `gen_neg`, `gen_idiv`, `gen_add`).
8. 인라인: `:1778` `InlineCtx`, `:1837-1848` 한도, `:1881` `inline_cost_fits`, `:1926` `can_inline`, `:2142` `gen_inline_call`.
9. 해제와 취소: `:3924` `pushRelease`, `:4039` `push_cancel_site`, `:4101` `gen_cancel_pads`, `:4179` `push_site_ptr_layout`.
10. 점프: `src/chunk.zig:654-760`. 소비자: `src/thread.zig:162` `patch_frame_ptrs`, `:635` `unwindFiber`, `:1449` `growStackPrecise`, `src/debug.zig:690` `allocStackTrace`.

새 opcode를 넣을 때 건드리는 곳은 `src/vm.h`(enum, 위치 주의), `src/vm.c`(`JENTRY` 같은 위치 + `CASE`), `src/bytecode.zig`(enum, `getInstLenAt`, `write_inst`, 개수 테스트), `src/bc_gen.zig`(낮추는 자리)다. `and_64`(`132d5504`)가 최소 사례다. JIT 대응은 하지 않는다(JIT가 없다).

## 6. 실험

예제는 `/private/tmp/claude-501/s/457574095766/scratchpad/ex/04/`에 있다. 실행은 `cyber x.cy`, 덤프는 `cyber compile x.cy`에서 `--chunk1`(core) 앞까지 자른 것이다. 덤프에서 경로와 반복되는 보조 함수(`print[int]` 등)는 지웠고 `...`는 생략, `#` 뒤는 덧붙인 주석이다. 모든 예제를 두 바이너리로 돌렸고, 출력과 덤프(실행마다 다른 `const_64` 주소를 빼면)가 같았다. 차이는 6.3절(출력 순서)과 6.4절(주소 값)에 적었다.

덤프의 main은 모두 같은 줄로 시작한다. `const_64 %1 = <주소>`, `addr`, `const_64` 넷, `store_64` 넷, `store_4w`. core 청크의 `@init`(전역 `Wyhash.secret [4]int`의 초기화)이 `@program_init`을 거쳐 main에 두 단계로 인라인된 것이다(코드 판독: core의 `@init` 덤프가 같은 명령). 아래에서는 생략한다.

### 6.1 산술, 상수 접기, 레지스터 재사용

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

출력(macOS · Linux 같음):

```
37
48
```

```
--start
0:126 .const_16s: %2 = 4                 # calc 인라인. 인자 임시 %2 %3 %4
0:129 .const_16s: %3 = 5
0:132 .const_16s: %4 = 6
0:135 .mul_ovf: %6 = %2 * %3 i64         # a * b
0:140 .add_ovf: %5 = %6 + %4 i64         # + c
0:145 .const_16s: %6 = 3                 # 반납한 %6을 다시 씀. sub에는 즉치형이 없다
0:148 .sub_ovf: %1 = %5 - %6 i64         # n의 슬롯 %1에 바로
0:153 .const_16s: %2 = 14                # 2 + 3 * 4는 sema가 접었다
0:156 .add_ovf: %3 = %1 + %2 i64
0:161 .mov: %4 = %3                      # print[int] → prints[int] → to_print_string[int]의
0:164 .mov: %12 = %4                     # 중첩 인라인마다 인자를 새 임시로 복사
0:167 .mov: %20 = %12
0:170 .const_64: %21 = 2
0:176 .call_host: %13 = int_fmt(%20..%22)
...
0:201 .mov: %4 = %1
0:204 .add_i16_ovf: %5 = %4 + 1 i64      # bump 인라인: y := x + 1
0:209 .const_16s: %6 = 2
0:212 .mul_ovf: %3 = %5 * %6 i64
...
--0 `fn calc`
0:271 .chk_stk: ret=1, frame=10          # 반환 1 + 호출 정보 4 + 매개변수 3 + 임시 2
0:274 .mul_ovf: %9 = %5 * %6 i64
0:279 .add_ovf: %8 = %9 + %7 i64
0:284 .const_16s: %9 = 3
0:287 .sub_ovf: %0 = %8 - %9 i64
0:292 .ret:
```

- 0.4.2의 같은 프로그램은 `imul` · `add` · `sub`였다. 0.5.0부터 `int` 산술은 모두 `_ovf`이고 마지막 피연산자가 폭(`i64`)이다.
- `mov` 사슬 `%3 → %4 → %12 → %20`은 인라인 세 단계가 각자 인자를 새 임시에 복사한 결과다. 평범한 지역 인자를 매개변수에 직접 묶지 않는 이유는 "본문 중에 호출자 지역이 바뀌지 않는다"는 보장이 없어서다(`project_bc_inline.md` "남은 것"). liveness나 copy propagation이 있으면 사라질 명령이다.
- `calc`는 인라인되었지만 독립 함수로도 생성된다(함수 값 · 인라인 밖 호출용).

### 6.2 호출, 반환 슬롯 재사용, 재귀의 한 단계 펼치기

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

출력(같음): `3628845`

```
--start
0:126 .const_16s: %6 = 10
0:129 .call: %1 = e2_call.tri(%6..%7) 0  # tri는 17노드 이상 + 루프 밖 지점: call. %1이 곧 x
0:134 .const_16s: %3 = 10                # fact는 자기 호출이 있어도 main에 한 단계 인라인
0:137 .const_16s: %5 = 1
0:140 .le: %4 = %3 <= %5
0:144 .jump_f: if (!%4) jmp @152
0:147 .const_16s: %2 = 1                 # 인라인된 `return 1`은 결과 슬롯 쓰기 +
0:150 .jump: jmp @170                    # 본문 끝으로 가는 jump
0:152 .const_16s: %10 = 1
0:155 .sub_ovf: %9 = %3 - %10 i64
0:160 .call: %4 = e2_call.fact(%9..%10) 1
0:165 .mul_ovf: %2 = %3 * %4 i64
0:170 .add_ovf: %3 = %1 + %2 i64
...
--0 `fn tri`
0:229 .chk_stk: ret=1, frame=9
0:232 .const_16s: %6 = 0
0:235 .const_16s: %7 = 0
0:238 .lt: %8 = %7 < %5
0:242 .jump_f: if (!%8) jmp @257
0:245 .add_ovf: %6 = %6 + %7 i64
0:250 .add_i16_ovf: %7 = %7 + 1 i64
0:255 .jump: jmp @238                    # 뒤로 가는 jump: CHECKPOINT
0:257 .mov: %0 = %6
0:260 .ret:
--1 `fn fact`
0:264 .chk_stk: ret=1, frame=15
...
0:312 .call: %8 = e2_call.fact(%13..%14) 1   # 펼친 복사본 안의 자기 호출은 call로 남는다
0:317 .mul_ovf: %6 = %7 * %8 i64
0:322 .mul_ovf: %0 = %5 * %6 i64
0:327 .ret:
0:328 .ret:                              # 호출 지점 하나의 빈 cancel pad
```

- `call: %1 = tri(%6..%7)`: 반환 슬롯 `%1`, base `%2`, 인자 `%6 = base + 4`. `x`의 슬롯을 막 예약한 직후라 `beginCall`이 그것을 반환 슬롯으로 썼다. 피호출자 `tri`의 `%5`(매개변수 `n`)가 호출자의 `%6`이다(`fp' = F + 2 - 1`).
- `fact`는 자기 호출 지점이 규칙 C(16노드 초과는 핫 지점만)에서 면제되어 한 단계 펼쳐진다(`project_bc_inline.md` "자기 호출 지점 한 단계 펼치기").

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

출력(macOS):

```
3
2147483647
0x0
9
-1
-9223372036854775808
panic: Integer overflow.

e3_ovf.cy:2:12 f64:
    return a + b
           ^
e3_ovf.cy:19:7 main:
print(f64(int.max, 1))
      ^
```

Linux는 같은 줄들이 나오되 panic 메시지(stderr)가 일반 출력(stdout)보다 먼저 찍혔다. 두 스트림을 한 파일로 모은 실행에서 Docker 안의 stdout이 블록 버퍼링된 결과로 보이며(추정), 내용과 종료 코드(1)는 같다.

```
--0 `fn f64`
0:535 .add_ovf: %0 = %5 + %6 i64
--1 `fn f32`
0:547 .add_ovf: %0 = %5 + %6 i32         # 같은 명령, 폭 피연산자만 다르다
--2 `fn fraw`
0:559 .add: %0 = %5 + %6                 # raw는 감긴다
--3 `fn dec`
...  const_16s + sub_ovf                  # x - 1: 두 명령
main에서:
0:337 .const_64: %8 = 9223372036854775807
0:343 .const_16s: %9 = 1
0:346 .call: %2..%4 = Int.checked_add(%8..%10) 11   # ?int 반환: 2슬롯
0:351 .is_zero: %4 = (%2 == 0)           # 태그 검사
0:354 .jump_t: if (%4) jmp @362          # lnot 없이 jump_t (0.4.3)
0:357 .mov: %1 = %3
0:360 .jump: jmp @368
0:362 .const_64: %1 = 18446744073709551615   # -1은 6유닛 const_64
...
0:411 .const_64: %2 = 9223372036854775807
0:417 .const_16s: %3 = 1
0:420 .add: %1 = %2 + %3                 # wrapping_add 인라인: 감기는 add
...
0:464 .const_64: %2 = 9223372036854775807
0:473 .add_ovf: %1 = %2 + %3 i64         # 마지막 줄의 panic: 인라인된 f64 본문
```

- 마지막 panic의 트레이스가 `f64` · `main` 두 프레임인 것은 `add_ovf`가 main에 인라인되어 있어도 `inline_sites`가 프레임을 펼치기 때문이다.
- 덤프의 결함 하나(실행 확인): `f32` 호출 쪽의 `i32(...)` 상수는 `const_32:`로 찍히고 피연산자가 비어 있다. 7.2절.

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

출력(macOS):

```
frame: %0=6017803697856, info=10, ret_pc=bytecode.Inst@579210b2312, ret_fp=value.Value@57921062000
  locals: %5=3, %6=4, %7=34, %8=66560, %9=6017803559878, %10=6017803231240, %11=12297829382473034410,
34
```

Linux는 주소 값(`%0`, `ret_pc`, `ret_fp`, `%9`, `%10`)만 다르고 나머지는 같다.

- `info=10`은 `CALL_INST_LEN 5 << 1`(4.5절).
- `%0`은 아직 `return` 전이라 0이 아닌 쓰레기 값이다. `CHK_STK`가 반환 슬롯을 비우지 않는다.
- `%5=3, %6=4`가 매개변수, `%7=34`가 `c`. `%8 = 66560 = 0x10400`은 `dump_frame` 호스트 호출의 callinfo(`VALUE_HOSTCALLINFO`, `src/vm.h:107`: `4 << 8 | 1 << 16`)이고 `%9`, `%10`은 같은 호출의 반환 pc와 fp다. 덤프는 이 호출을 `call_host: %8 = dump_frame(%12..%12)`로 찍는다(반환 슬롯 0, base `%8`).
- `%11 = 0xAAAAAAAAAAAAAAAA`는 한 번도 쓰이지 않은 슬롯이다. ReleaseSafe의 Zig 할당자가 새 메모리에 채우는 값으로 보인다(추정).

### 6.5 해제 삽입과 cancel pad

```cy
type Res:
    id int

fn (&Res) @deinit():
    print('drop %{self.id}')

fn work(n int) -> int:
    r := Res{id=n}
    s := 'n=%{n}'
    k := s.len()
    return r.id + k

fn heap(n int) -> int:
    p := ^Res{id=n}
    return p.id * 2

print(work(7))
print(heap(8))
```

출력(같음):

```
drop 7
10
drop 8
16
```

```
--1 `fn work`
0:456 .chk_stk: ret=1, frame=38
0:459 .mov: %6 = %5                      # r := Res{id=n}: 레지스터에 바로
...
0:526 .call_host: %19 = interpolate(%26..%28)
0:531 .mov_3: %7 = %19                   # s: str 3슬롯
0:534 .addr: %23 = &%16                  # 보간의 임시 조각 배열 소멸
0:537 .call: core.@destruct(%23..%24) 8
0:542 .addr: %23 = &%10
0:545 .call: core.@destruct(%23..%24) 7
0:550 .addr: %15 = &%7
0:553 .call_host: %10 = len(%15..%16)
0:558 .add_ovf: %0 = %6 + %10 i64        # 반환값을 먼저 쓰고
0:563 .addr: %11 = &%7
0:566 .dtor_str: destruct [%11]          # s 해제 (intrinsic)
0:568 .addr: %15 = &%6
0:571 .call: core.@destruct(%15..%16) 10 # r 해제 → Res.@deinit
0:576 .ret:                              # 본문 끝
0:577 .addr: %37 = &%10                  # 여기서부터 cancel pad 6개
0:580 .call: core.@destruct(%37..%38) 7
0:585 .addr: %37 = &%6
0:588 .call: core.@destruct(%37..%38) 10
0:593 .ret:
...
0:655 .addr: %16 = &%7
0:658 .dtor_str: destruct [%16]
0:660 .addr: %20 = &%6
0:663 .call: core.@destruct(%20..%21) 10
0:668 .ret:
0:669 .ret:
--2 `fn heap`
0:673 .chk_stk: ret=1, frame=9
0:676 .new: %6 = Res{size=8}
0:680 .store_64: [%6 + 0] = %5
0:684 .load_64: %7 = [%6 + 0]
0:688 .const_16s: %8 = 2
0:691 .mul_ovf: %0 = %7 * %8 i64
0:696 .release: %6.rc -= 1; jmp 11       # rc가 0이 아니면 다음 두 명령을 건너뜀
0:699 .mov: %11 = %6
0:702 .call: core.@deinitObject(%11..%12) 12
0:707 .ret:
0:708 .ret:                              # @deinitObject 호출 지점의 패드
--10 `fn @destruct[Res]`
...
0:987 .call_host: %12 = @borrow_push(%17..%21)   # 0.5.8 alias exclusivity의 런타임 표
...
0:1003 .call: Res.@deinit(%10..%11) 0
0:1008 .mov: %10 = %5
0:1011 .call_host: %6 = @borrow_pop(%10..%11)
```

- `work`의 호출 지점은 6개(`int_fmt`, `interpolate`, `@destruct` 셋, `len`)이고 패드도 6개다. 각 패드는 그 지점에 살아 있던 지역만 소멸한다(앞쪽 패드는 `%10` · `%6`, 뒤쪽 패드는 `s`의 `%7`과 `r`의 `%6`). 본문 118유닛 뒤에 패드 93유닛이다.
- 해제 순서는 선언 역순이다(`s` 뒤 `r`). 반환값을 `%0`에 먼저 쓰고 해제하므로 `@deinit`이 반환값을 바꿀 수 없다.

### 6.6 동적 호출과 스택 이동 보정

`src/test/functions/stack_grow_ptr_patch.cy`와 같은 구성이다. 20000 단계 재귀가 스택을 옮기게 하고, 그 전에 잡은 `&x`를 읽는다.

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
    ... (via_ptr와 같다)

type Deep trait:
    fn go() -> int

type D:
    with Deep
    n int

fn (&D) go() -> int:
    return rec(self.n)

fn via_trait(d &Dyn[Deep], p &int) -> int:
    ... (r := d.go())

x := 42
p := &x
print(rec(20000))
print(p.*)
print(via_ptr(rec, &x))
print(via_union(rec, &x))
d := D{n=20000}
print(via_trait(&d, &x))
```

출력(같음):

```
20000
42
20043
20043
20043
```

```
--1 `fn via_ptr`
0:552 .mov: %12 = %5                     # callee 슬롯 = base + 3
0:555 .const_16s: %13 = 20000            # 인자 = base + 4
0:558 .call_ptr: ?..%9 = %12(%13..)      # base %9
0:560 .load_64: %10 = [%6 + 0]           # 호출 뒤 p.*: 보정된 주소를 읽는다
--2 `fn via_union`
0:608 .call_union: ?..%9 = call_union(%13..)
--4 `fn via_trait`
0:672 .mov_2: %13 = %5                   # Dyn[Deep] 2슬롯이 callee 슬롯과 인자 0을 덮는다
0:675 .call_trait: ?..%10 = %13.vtable[0](%14..)
```

0.4.2에서 이 프로그램의 `print(p.*)`와 `via_union`은 `-6148914691236517206`(`0xAAAA...`, 해제된 옛 스택)을 냈다(옛 04장 7.1절 기록, F-10). 0.4.4(`c94f1569`)부터 기대값이다.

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

출력(같음, 종료 코드 1):

```
panic: Division by zero.

e9_trace.cy:2:12 div:
    return a / b
           ^
e9_trace.cy:5:12 outer:
    return div(100, x) + 1
           ^
e9_trace.cy:10:10 main:
    s += outer(2 - i)
         ^
```

```
--start
0:132 .const_16s: %4 = 3
0:135 .lt: %3 = %1 < %4
0:139 .jump_f: if (!%3) jmp @178
0:142 .const_16s: %6 = 2
0:145 .sub_ovf: %5 = %6 - %1 i64
0:150 .const_16s: %7 = 100               # outer · div 모두 main에 인라인(루프 안 지점)
0:153 .mov: %8 = %5
0:156 .idiv: %6 = %7 / %8                # panic이 나는 명령은 main 프레임 안
0:161 .add_i16_ovf: %4 = %6 + 1 i64
0:166 .add_ovf: %2 = %2 + %4 i64
```

VM의 프레임은 main 하나지만 트레이스는 세 프레임이다. `idiv`의 디버그 심볼이 `div` 프레임 · `div` 소스 위치로 기록되고, `inline_sites`의 중첩 구간(`div` ⊂ `outer`)이 `outer`와 `main`을 붙인다. 덤프의 `idiv`는 폭 피연산자(`bits`, 0.5.0)를 찍지 않는다.

### 6.8 레지스터 안의 레코드, 1바이트 필드, `&지역` 인자 묶기

```cy
type Pt:
    x int
    y int

type Flag:
    on bool
    n int

fn sum(p &Pt) -> int:
    return p.x + p.y

p := Pt{x=3, y=4}
p.x = p.x + 10
q := Pt{x=p.y, y=p.x}
f := Flag{on=true, n=5}
var o ?int = 7
if o |v|:
    print(v + sum(&q))
print(f.on)
```

출력(같음):

```
24
true
```

```
0:126 .const_16s: %1 = 3                 # Pt{x=3, y=4}: 필드 레지스터에 바로
0:129 .const_16s: %2 = 4
0:132 .add_i16_ovf: %1 = %1 + 10 i64     # p.x = p.x + 10: addr/load/store 없음
0:137 .mov: %3 = %2                      # q := Pt{x=p.y, y=p.x}: fresh 목적지에 바로
0:140 .mov: %4 = %1
0:143 .addr: %7 = &%5                    # Flag는 bool 필드가 있어 메모리 경로
0:146 .true: %8 = true
0:148 .const_16s: %9 = 5
0:151 .store_8: [%7 + 0] = %8
0:155 .store_64: [%7 + 8] = %9
0:159 .const_16s: %7 = 1                 # ?int: 태그 1, 값 7을 임시에 만든 뒤
0:162 .const_16s: %8 = 7
0:165 .mov_2: %9 = %7                    # o로 복사 (fresh 경로를 타지 않음)
0:168 .is_zero: %11 = (%9 == 0)
0:171 .jump_t: if (%11) jmp @227
0:174 .mov: %12 = %10                    # v
0:177 .add_ovf: %14 = %3 + %4 i64        # sum(&q) 인라인: p.x + p.y가 q의 레지스터 직접
0:182 .add_ovf: %13 = %12 + %14 i64
...
0:227 .addr: %10 = &%5                   # f.on: addr + load_8
0:230 .load_8: %9 = [%10 + 0]
```

- `sum(&q)`의 매개변수 `p`는 본문이 대입하지 않으므로 `q`의 레지스터에 묶였다(`.addr_of`). 0.4.2라면 `addr %t = &%3` 후 `load_64` 둘이었다.
- `var o ?int = 7`은 임시에 만든 뒤 `mov_2`다. 선언에 타입이 붙어 값이 option으로 감싸지는 경로가 `fresh` 직접 쓰기를 거치지 않는 것으로 보인다(덤프로 확인, 원인은 코드에서 확인하지 않음).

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

출력(같음):

```
55
say 1
say 2
say 3
7
say 4
say 5
-1
```

```
0:145 .mov: %5 = %2                      # a, b = b, a + b: 오른쪽을 숨은 지역 _multi에 모두 계산
0:148 .add_ovf: %6 = %1 + %2 i64
0:153 .mov: %1 = %5                      # 그다음 왼쪽부터 대입
0:156 .mov: %2 = %6
...
0:212 .call: %5 = e4_multi.say(%10..%11) 0
0:220 .call: %7 = e4_multi.say(%12..%13) 0
0:228 .call: %8 = e4_multi.say(%13..%14) 0
0:233 .mul_ovf: %6 = %7 * %8 i64
0:238 .add_ovf: %4 = %5 + %6 i64         # say(1)의 결과 %5가 임시로 살아 있다
...
0:289 .call: %5 = e4_multi.say(%10..%11) 0   # p, q := ...: _multi 둘에 호출 결과
0:297 .call: %6 = e4_multi.say(%11..%12) 0
0:302 .mov: %7 = %5                      # take: _multi에서 p, q로
0:305 .mov: %8 = %6
```

- 맞바꾸기 한 번에 `mov` 셋 + `add_ovf` 하나다. Python · Go · Lua의 "오른쪽을 먼저 다 계산" 의미를 숨은 지역으로 구현하므로(`project_multi_assign.md`), 실제로 필요한 임시는 하나(`b`의 옛 값)인데 둘을 쓴다. 숨은 지역에서 이름 있는 지역으로 옮기는 `mov`도 지역 별칭(coalescing)이 없어 남는다.
- `say(1) + say(2) * say(3)`의 순서는 생성기가 따로 지키지 않는다. 호출이 식 트리 안에 남아 있으면 `genExpr`의 왼쪽 → 오른쪽 재귀가 곧 평가 순서다. 0.4.8의 수정(F-98)은 sema가 문장을 끌어올리는 경우(메서드 수신자 임시, `await`, `!`의 분기)에만 앞 피연산자를 `_seq` 지역에 먼저 계산해 두는 것이다(`project_eval_order.md`). 생성기 쪽에서 본 규칙은 "IR 지역 id의 순서를 깨지 않는 방법으로만 순서를 고친다"이다.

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

출력(같음):

```
0
1
2
a: first
a: last
FiberStatus.done
```

```
--0 `fn count`
0:309 .chk_stk: ret=2, frame=10
0:312 .ret_gen: ret gen(type=155, %6..%10, resume_off=5, ret_size=2)   # 첫 호출: 힙 프레임 만들고 복귀
0:317 .const_16s: %7 = 0                 # resume_off=5: 여기서 재개
0:320 .lt: %8 = %7 < %6
0:324 .jump_f: if (!%8) jmp @344
0:327 .const_16s: %0 = 1                 # ?int 태그 1 (some)
0:330 .mov: %1 = %7
0:333 .ret_y: yield ret=2, resume_off=4, done=false
0:337 .add_i16_ovf: %7 = %7 + 1 i64
0:342 .jump: jmp @320
0:344 .addr: %8 = &%0
0:347 .const_16s: %9 = 0
0:350 .store_64: [%8 + 0] = %9           # 태그 0 (none)
0:354 .ret_y: yield ret=2, resume_off=4, done=true
--1 `fn steps`
...
0:475 .call: core.@destruct(%20..%21) 15
0:480 .suspend_op:                        # 1유닛. Fiber.pc = 481
0:481 .addr: %13 = &%7
--4 `fn Generator[fn(int) -> int].next`
0:817 .gen_next: %7..%9 = next(%6)
```

- `ret_gen`의 `%6..%10`은 힙 프레임 범위이고, 끝(`10`)은 본문을 다 만든 뒤 `max_regs`로 패치된 값이다(4.2절).
- 제너레이터는 `count` 프레임이 소비자 스택에 복사되어 돈다. `Generator.next`는 `gen_next`를 품어 인라인 허용 목록 밖이라 `call`로 남는다.
- `fiber steps('a')`는 `core.@new_fiber`를 부르고, `resume`은 core의 `Fiber.resume` 호출이다. `fiber_resume` 명령은 그 함수 안에 있다.

### 6.11 컴파일러 한계

257개 지역(`v0` ~ `v256`)을 선언한 함수와 65536바이트 문자열 리터럴을 생성해 돌렸다(`e12_locals.cy`, `e12_str.cy`). 두 바이너리 모두 종료 코드 1.

```
CompileError: Too many local variables. A function can have at most 256 locals, including hidden temporaries.

e12_locals.cy:258:5:
    v256 := 256
    ^~~~
```

```
CompileError: String literal too long. A string literal can have at most 65535 bytes. Split it and join the parts at runtime.

e12_str.cy:1:6:
s := 'aaaa...
     ^~~~...
e12_str.cy:1:1:
s := 'aaaa...
^~~~...
```

지역 한계는 sema가 센다(`checkLocalLimit`, 0.4.4 `04096230`). IR local id가 `u8`이라서다. 레지스터 번호는 `u16`이라 지역 한계가 먼저 걸린다. 문자열 오류는 위치를 두 번(리터럴, 선언문) 찍는다. 7.2절.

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

출력(같음): `70052`

```
0:126 .fn_vm:                            # 함수 값: 피연산자 없음으로 찍힘
...
0:146 .const_32:                         # i32 상수: 피연산자 없음
--0 `fn f`
0:212 .imod:                             # a % b
0:216 .mov: %11 = %7
0:219 .f2i:                              # int(x)
...
0:234 .call: %11 = Int.**(%16..%18) 7    # ** 는 core 함수 호출이다
...
0:249 .sext: %14 = sext(32, %8)
```

`write_inst`(`src/bytecode.zig:235`)에 case가 없는 명령은 이름만 찍는다. 코드 판독으로 센 목록은 `const_32`, `mov_n`, `fmod`, `fmod32`, `mod`, `imod`, `pow`, `not`, `f2i`, `f32_2i`, `i2f`, `i2f32`, `u2f`, `u2f32`, `fabs`, `f32abs`, `fn_vm`, `fn_host`, `extern_func`, `gen_end`, `retain_nz`다(실행 확인은 `fn_vm`, `const_32`, `imod`, `f2i`). `ret_0` · `ret` · `nop32` · `trap` · `trap_debug` · `end` · `suspend_op` · `fiber_end`는 피연산자가 원래 없다.

## 7. 0.4.2 → 0.5.10: 무엇이 왜 바뀌었나

### 7.1 변경 표

| 릴리스 | 변경 | 근거 |
|---|---|---|
| 0.4.3 | 인라인 1 ~ 5단계(leaf → 본문 안 호출 → 중첩 깊이 3 · `#[inline]` → 루프 → 호출 지점 규칙), 레지스터 안 레코드 필드, `&지역` 인자 묶기, `fresh` 목적지, `and_64`, `jump_t` 수정, `enter_jit` · JIT · 상수 풀 삭제, `mainStackSize` 수정 | `project_bc_inline.md`, `project_bc_register_fields.md`, `docs/releases/0.4.3.md`, F-61 |
| 0.4.4 | 컴파일러 한계(지역 256, 매개변수 255, 필드 255, 점프 거리, 문자열 길이)를 Zig panic · 오동작에서 컴파일 오류로. 스택 이동 보정의 main 프레임 · 간접 호출 구멍 | `project_compiler_limits.md`(F-08 · F-09 · F-24), `project_stack_ptr_patch.md`(F-10) |
| 0.4.5 | `asr` 명령 | F-83 |
| 0.4.7 | stackful fiber 명령 셋 | `project_coroutines.md` "Fiber 구현" |
| 0.4.8 | 피연산자 평가 순서 left-to-right | `project_eval_order.md`(F-98) |
| 0.4.9 | cancel pad와 `cancel_table`, `u2f` · `u2f32` | `project_coroutines.md` "취소 구현", `docs/releases/0.4.9.md` |
| 0.4.13 | 스택 이동 보정의 wasm32 · 절반 case · 패드 레이아웃(F-156 ~ F-159) | `project_stack_ptr_patch.md` |
| 0.4.19 | C 백엔드(`-tcc` · `-cc`, `src/aot.c`, `cgen.zig`의 프로그램 생성 쪽) 삭제 | `docs/releases/0.4.19.md`, `project_direction.md` "백엔드"(F-195) |
| 0.5.0 | 부호 있는 정수 overflow 검사 명령 다섯, `idiv`의 폭, 다중 대입 | `project_int_overflow.md`(F-219 · F-220), `project_multi_assign.md` |
| 0.5.7 | `chk_err_set` | `project_error_sets.md` |
| 0.5.10 | std · core 본문을 닿을 때만 sema · 생성 | `project_startup_compile_cost.md` |

### 7.2 C 백엔드 제거의 의미

C 백엔드는 IR에서 C를 만들어 TinyCC나 시스템 C 컴파일러로 넘기는 두 번째 백엔드였다. 0.4.19의 확인 결과 어떤 스크립트도 컴파일하지 못했고(`print(1.5)` 한 줄이 'CompileError: Expected function implementation.'), IR 범위도 문장 30개 중 21개 · 식 73개 중 56개만 다뤘다(부호 있는 산술, 클로저, `switch` 식, 제너레이터, fiber 없음). 되살리는 일이 "백엔드를 새로 만드는 크기"라는 판단으로 지웠다. 이 장에 대한 함의는 셋이다.

1. IR의 의미를 정의하는 구현이 바이트코드 생성기 하나가 되었다. differential testing(두 백엔드의 결과 비교)의 기회도 함께 사라졌다.
2. bc_gen이 IR을 해석하는 방식(평가 순서, 좁은 정수의 위쪽 비트 규약, 해제 위치)이 사실상의 사양이 되었다. 새 IR 코드나 opcode에 다른 백엔드를 맞출 부담이 없다.
3. 네이티브 경로는 "다시 한다면 LLVM으로 새로"(`project_direction.md`)다. `cgen.zig`의 남은 1,010줄은 FFI(`#[extern]` 바인딩의 C 래퍼 생성)용이다.

### 7.3 옛 04장 발견의 현재 상태

| 옛 기록 | 지금 |
|---|---|
| 7.1 스택 이동 때 main 프레임 · 간접 호출의 포인터 미보정(F-10) | 0.4.4 `c94f1569`에서 고침. 6.6절이 재현 프로그램을 돌려 `42` · `20043`을 확인(실행 확인) |
| 7.2 지역 257개, 점프 16비트, 문자열 16비트 길이가 Zig panic · 세그폴트 · 잘림(F-08 · F-09 · F-24) | 0.4.4에서 모두 컴파일 오류. 6.11절(지역 · 문자열, 실행 확인). 점프는 lib-test `Jumps past the one-slot offset are compile errors...`가 지킨다(코드 판독) |
| 7.3 `mainStackSize`가 `0xAAAA` | 0.4.3 `07e66fad`에서 고침(`src/bc_gen.zig:676-679`) |
| 7.4 `write_inst`의 어긋남(F-62) | 위치 어긋남은 0.4.3에서 고쳤다. 그러나 case 자체가 없는 명령 21개는 여전히 피연산자를 찍지 않는다(6.12절, 실행 확인). 발견 표의 "덤프 피연산자는 이제 믿어도 된다"는 이 명령들에는 맞지 않는다 |
| 7.4 `ByteCodeBuffer.clear()`, 상수 풀, `selectForDstInst` 등 죽은 코드(F-61) | 0.4.3에서 삭제 |
| 7.4 `inline_max_reg_end`의 "Registers are u8 indexed by the VM" 주석 | 남아 있다(`src/bc_gen.zig:1847`, 같은 취지의 `:1717` "u8 register window"). `Reg`는 u16, `chk_stk` 프레임 크기도 u16이다 |
| 2.8 "목적지가 임시" 힌트 비트는 JIT만 읽는다 | JIT가 지워져 읽는 곳이 없다. 생성기는 여전히 비트를 세운다(`pushCode2` · `pushFCode2`) |
| 2.10 인라인은 한 단계 | 0.4.3에서 중첩 깊이 3. 6.1절의 `print` 사슬, main 첫머리의 `@program_init` → `core.@init`이 그 예 |

## 8. 열린 문제 · 건전성 구멍 · 미완 지점

1. 검증기 없는 신뢰. 바이트코드는 같은 프로세스의 컴파일러가 만들고 곧바로 실행하며, 저장 · 로드 경로가 없다. 그래서 Wasm · JVM식 verifier가 없어도 공격 표면은 컴파일러 버그에 한정된다. 그러나 명령 길이(`getInstLenAt`)와 VM의 `pc += N`, enum 위치와 `JENTRY` 위치가 두 곳에 따로 적혀 있고, 어긋나면 조용히 다른 명령이 실행된다. Trace 빌드의 인자 수 검사 말고는 구조적 보장이 없다. Debug 빌드에서 생성된 각 함수를 `getInstLenAt`으로 걸어 opcode 경계와 점프 목적지가 명령 시작인지 확인하는 패스는 싸고 효과가 크다(제안).
2. pointer layout의 완전성. 레이아웃이 빠진 지점에서 스택이 옮겨지면 dangling borrow가 된다. 이 구멍은 F-10, F-156 ~ F-159로 네 번 드러났다. 남은 의심 지점은 `project_stack_ptr_patch.md` "남은 것"이 적은 C 콜백 경로다: `CALL_HOST`는 `t->c.pc = NULL`로 프레임을 열고 `genCallExternPtr`(`src/bc_gen.zig:1680`)의 지점에는 레이아웃이 없다. 검증 수단은 "20000 단계 재귀가 우연히 재할당을 일으키는 것"에 기댄다. 스택을 매 성장마다 강제로 옮기는 테스트 모드는 코드에서 찾지 못했다(코드 판독: `thread.zig`에 그런 설정이 없다). Go runtime은 이 부류의 버그를 잡는 디버그 장치를 `runtime/stack.go`에 둔다: `stackPoisonCopy`(복사 때 접근하면 안 되는 스택을 쓰레기 값으로 채움), `stackFaultOnFree`(옛 스택을 noaccess로 매핑), `stackForceMove`(같은 크기로 스택을 강제 이동시키는 sentinel). 같은 장치, 특히 호출마다 스택을 옮기는 모드와 옛 스택 오염이 필요하다.
3. 보수적 지도 + 값 범위 검사. 포인터일 수 있는 슬롯의 값이 옛 스택 범위면 고친다. 표시된 슬롯이 포인터가 아닌 값을 담는 경우(설정 전 필드, 조건이 넘쳐 빠진 태그 검사)에 그 값이 우연히 범위 안이면 잘못 고쳐진다. 확률은 낮지만 증명된 것은 없다.
4. cancel pad 밖의 임시. `seq_pending`이 덮지 못한 식 모양(인덱스 식, 캐스트 인자 등)의 소유 임시는 취소 때 누수된다. "누수는 있어도 이중 해제는 없다"는 지금 sema의 지역 상태 관리에서 나오는 성질이고, 생성기 쪽에서 구조적으로 보장하는 장치(예: 패드가 해제하는 레지스터 집합 ⊆ 지점의 live 집합 검사)는 없다.
5. 다중 슬롯 값의 복사 비용. `str` 하나가 3슬롯이고 6.5절 · 6.10절에서 `copy_str` · `mov_3`이 반복된다. Swift는 큰 값 타입을 ABI 수준에서 간접 전달(by reference)로 바꿔 복사를 줄이고, Rust는 move가 의미상 memcpy이고 그 제거를 MIR의 destination propagation과 LLVM에 맡긴다. Cyber는 생성기가 liveness를 모르므로 "마지막 사용 뒤의 복사 제거"를 할 자리가 없다. sema의 last-use 정보(06장)를 IR에 실어 bc_gen이 `mov`를 별칭으로 바꾸게 하는 길이 있다.
6. 인라인의 `mov` 사슬. 중첩 인라인마다 인자를 새 임시에 복사한다(6.1절). 평범한 지역 인자를 묶지 못하는 이유는 "본문 중에 호출자 지역이 바뀌지 않는다"는 보장이 sema에 없어서다. sema 안에서 도는 borrow checker(독립 pass가 아니다)가 이미 계산하는 정보다.
7. superinstruction의 선택. 지금은 측정으로 손으로 골랐다(`add_i16`, `add_mul_i16`, `and_64`). 뺄셈 즉치(`x - k` → `add_i16 -k`, `k = -32768` 제외), 음수 즉치(`const_16s`의 부호 있는 범위), 비교 + 조건 점프 융합이 후보다. opcode가 144개이고 `u8` opcode 공간에 여유가 있지만, dispatch 표가 커지면 i-cache 압박이 는다. 자동 선택(프로파일에서 빈번한 쌍을 뽑는 방식)은 없다.
8. 덤프 도구. 6.12절의 21개 명령은 덤프에서 피연산자가 보이지 않는다. 결정 문서들이 성능 근거로 "덤프 명령 줄 수"를 쓰는 만큼 덤프의 정확성은 측정 도구의 정확성이다.
9. 코드 크기. cancel pad가 호출 지점마다 붙고(6.5절 `work`는 본문의 약 80%), 인라인은 +27%를 남겼다. 0.5.10의 지연 본문 생성이 시작 비용을 되돌렸지만, 도달한 함수의 크기는 그대로다. 패드를 지점의 live 집합 기준으로 접두사 공유(긴 패드의 꼬리로 짧은 패드가 뛰어드는 방식)하면 줄일 수 있다(제안).

## 9. 이해도 확인 Q&A

### Q1. 이 생성기에는 liveness 분석이 없다. 그런데도 레지스터를 재사용할 수 있는 근거는 무엇이고, 무엇을 놓치는가?

A: 임시의 lifetime이 식 트리의 구조와 일치한다는 사실이다. `genExpr`의 재귀가 반환되면 그 하위 식의 임시는 더 쓰이지 않으므로 `pop_regs`로 반납하고 다음 피연산자가 같은 번호를 쓴다(6.1절의 `%6`). 지역은 블록 단위로 반납된다. 놓치는 것은 이름 있는 지역의 lifetime이 블록보다 짧은 경우(마지막 사용 이후의 슬롯), 그리고 값이 한 슬롯에서 다른 슬롯으로 옮겨진 뒤 원본이 죽는 경우(6.1절 · 6.9절의 `mov` 사슬)다. 전자는 프레임 크기를, 후자는 명령 수를 늘린다.

### Q2. 반환 슬롯을 프레임 맨 앞에 두는 설계(`chk_stk`가 fp를 당긴다)의 이득과 대가는?

A: 이득은 반환값 복사가 없다는 것이다. 피호출자가 `%0`에 쓴 값이 곧 호출자의 반환 임시이고, `beginCall`이 목적지 지역을 반환 슬롯으로 쓰면 `mov`조차 없다. 대가는 (1) 모든 함수가 `chk_stk`로 시작해야 하고 피호출자 코드가 자기 반환 크기를 알아야 한다, (2) 반환 슬롯이 호출 정보보다 아래에 있어 `RET_N`이 반환 크기를 피연산자로 받아 복귀 정보 위치를 계산한다, (3) 반환 슬롯이 0으로 초기화되지 않으므로(인자가 그 슬롯을 읽을 수 있음) 덤프와 GC 같은 외부 관찰자가 쓰레기 값을 본다(6.4절). Cyber에는 스택을 스캔하는 GC가 없어 (3)이 건전성 문제가 되지 않는다. 스택 스캐닝 수집기를 도입하면 바로 문제가 된다.

### Q3. 인라인이 트레이스를 보존하는 장치를 설명하고, 그 장치가 깨지는 조건을 하나 들어라.

A: 인라인마다 `funcs_debug`에 callee 항목을 만들고, 본문 명령의 디버그 심볼을 callee 프레임 · callee 소스 위치로 기록하며, `inline_sites`에 pc 구간과 부모 구간을 남긴다. `allocStackTrace`는 pc를 포함하는 가장 안쪽 구간에서 부모를 따라 프레임을 펼친다. 이 펼치기는 구간이 올바르게 중첩된다(부모가 자식보다 먼저 등록되고 자식 구간이 부모 구간 안에 있다)는 전제에 기댄다. 구간을 본문 생성 전에 자리 잡는 이유가 이것이다. 깨지는 조건의 예: 인라인 본문의 명령을 나중에 다른 위치로 옮기는 변환(예: 차가운 경로를 함수 끝으로 모으는 최적화)을 넣으면 구간 `[start, end)`가 더 이상 연속이 아니게 된다. `project_bc_inline.md` "남은 것"이 차가운 블록 공유를 어렵다고 적은 이유 중 하나다.

### Q4. overflow 검사를 별도 opcode로 둔 것과, 검사 없는 `add` 뒤에 `jump_if_overflow`를 두는 것을 비교하라.

A: 별도 opcode는 dispatch 한 번에 연산과 검사를 끝내고 정상 경로에 명령이 늘지 않는다. 대가는 opcode 수(다섯 개)와 `bits` 피연산자로 인한 명령 길이(4 → 5유닛)다. 플래그 기반 분기는 VM 슬롯에 플래그 상태가 없어 결과를 다시 계산해야 하고 dispatch가 하나 늘어난다. 폭 피연산자 하나로 `i8` ~ `i64`를 같은 opcode로 처리한 것은 좁은 정수의 위쪽 비트가 미정이라는 규약(4.4절)과 맞물린다: 검사 명령이 입력을 직접 부호 확장하므로 생산자가 정규화할 필요가 없다.

### Q5. cancel pad는 "정상 경로에 명령을 더하지 않는다". 그 주장이 성립하는 범위와 성립하지 않는 비용은?

A: 성립하는 범위는 명령 실행 수다. 패드는 함수 본문 뒤에 있고 정상 실행은 그곳에 닿지 않는다(본문의 마지막 `ret` 뒤). 표 조회는 취소 때만이다. 성립하지 않는 비용은 (1) 코드 크기(6.5절에서 본문의 약 80%), (2) 컴파일 시간(sema의 `semaCancelPad`와 생성기의 상태 사본), (3) 인라인 제약(`inline_keeps_cancel`이 소멸 루틴과 일반 함수의 혼합을 막는다), (4) 지점마다의 `bc_local_map` · 포인터 레이아웃 사본에 드는 컴파일 메모리다. C++ zero-cost 예외도 같은 트레이드오프(실행 시간 대신 크기와 표)를 고른다.

### Q6. 스택을 옮기는 설계(Cyber, Go)와 옮기지 않는 설계(Rust 네이티브, 고정 크기 fiber 스택)를 borrow 의미론의 관점에서 비교하라.

A: borrow가 스택 주소인 한, 스택을 옮기면 모든 borrow를 찾아 고쳐야 한다. 이것은 GC가 포인터를 찾는 문제와 같은 구조이고, 그래서 Cyber는 GC가 없는데도 GC류의 포인터 지도(pointer layout)를 유지한다. 옮기지 않으면 지도가 필요 없지만 스택 크기를 미리 정해야 하고(fiber 수만큼 예약 메모리), 넘치면 guard page에 의존한다. Cyber는 fiber 스택을 512바이트에서 시작해 키우는 쪽을 골라 fiber를 싸게 만들었고, 그 대가가 F-10 · F-156 ~ F-159 계열의 결함이다. 대안으로 borrow를 (스택 id, 오프셋)으로 표현하면 이동에 강하지만 모든 역참조가 비싸진다.

### Q7. `a, b = b, a + b`가 명령 넷이 되는 이유를 설명하고, 셋으로 줄이려면 생성기가 무엇을 알아야 하는가?

A: sema가 리터럴이 아닌 오른쪽 값을 모두 숨은 지역(`_multi`)에 먼저 계산하므로 `mov %5 = %2`(b의 값), `add_ovf %6 = %1 + %2`(a + b), 그리고 대입 두 `mov`가 나온다. 최소인 셋(`add_ovf %t = %1 + %2; mov %1 = %2; mov %2 = %t`)으로 줄이려면 "오른쪽 값 중 어떤 것이 왼쪽 대입 순서에서 덮어써지기 전에 읽히는가"라는 간섭 관계를 알아야 한다. 병렬 대입을 순차 `mov`로 바꾸는 parallel move 문제(레지스터 할당기의 SSA destruction에서 쓰는 것)와 같다. 지금 생성기는 문장 하나 단위로 생성하고 숨은 지역과 이름 있는 지역의 관계를 모르므로 할 수 없다.

### Q8. Cyber 바이트코드를 파일로 저장해 배포하는 기능을 넣는다면, 이 장의 어떤 설계가 먼저 막히는가?

A: 세 곳이다. (1) 절대 주소: `call`의 u48 대상, `const_str`의 48비트 포인터, 전역 주소 `const_64`, `call_host`의 호스트 함수 포인터가 모두 프로세스 주소다. 재배치 표를 저장 형식으로 남겨 로드 때 다시 적용해야 한다. (2) 검증: 신뢰하지 않는 입력이 되므로 명령 경계, 점프 목적지, 레지스터 번호 < 프레임 크기, 타입별 슬롯 사용을 검사하는 verifier가 필요하다. 레지스터 VM의 검증은 각 슬롯의 타입 상태를 pc마다 추적해야 해서 Wasm의 스택 검증보다 무겁다(Dalvik의 verifier가 그 선례다). (3) 부가 표: 포인터 레이아웃과 cancel 표가 틀리면 메모리 안전이 깨지므로, 이 표들도 검증 대상이 된다.

## 10. 참고

논문 · 문서

- R. Ierusalimschy, L. H. de Figueiredo, W. Celes, "The Implementation of Lua 5.0", Journal of Universal Computer Science 11(7), 2005.
- Y. Shi, K. Casey, M. A. Ertl, D. Gregg, "Virtual Machine Showdown: Stack Versus Registers", ACM TACO 4(4), 2008, DOI 10.1145/1328195.1328197. (초록 확인: 명령 수 −46%, 코드 크기 +26%, AMD64에서 switch dispatch 1.48배, inline-threaded 1.15배. article 번호는 확인하지 못함.) 학회판은 Y. Shi, D. Gregg, A. Beatty, M. A. Ertl, VEE 2005(코드 크기 +25%).
- R. K. Dybvig, R. Hieb, T. Butler, "Destination-Driven Code Generation", Indiana University Computer Science TR 302, 1990.
- P. J. Landin, "The Mechanical Evaluation of Expressions", The Computer Journal 6(4), 1964.
- G. J. Chaitin, "Register Allocation & Spilling via Graph Coloring", SIGPLAN Symposium on Compiler Construction, 1982.
- M. Poletto, V. Sarkar, "Linear Scan Register Allocation", ACM TOPLAS 21(5), 1999.
- T. A. Proebsting, "Optimizing an ANSI C Interpreter with Superoperators", POPL 1995.
- M. A. Ertl, D. Gregg, "The Structure and Performance of Efficient Interpreters", Journal of Instruction-Level Parallelism 5, 2003.
- C. de Dinechin, "C++ Exception Handling for IA-64", First Workshop on Industrial Experiences with Systems Software (WIESS 2000), USENIX. (확인)
- H. Xu, F. Kjolstad, "Copy-and-Patch Compilation", OOPSLA 2021.
- A. Haas 외, "Bringing the Web up to Speed with WebAssembly", PLDI 2017.
- PEP 659, "Specializing Adaptive Interpreter"(CPython 3.11).
- V8 블로그, "Firing up the Ignition interpreter", 2016.
- Android 문서, "Dalvik bytecode" · "Dalvik executable instruction formats".
- Go 1.3 릴리스 노트(contiguous stack, 스택 값의 precise 스캔), Go `src/runtime/stack.go`(`copystack`, `adjustframe`, 디버그 상수).
- rustc `compiler/rustc_mir_transform/src/dest_prop.rs`(destination propagation의 조건).
- Itanium C++ ABI: Exception Handling.

저장소

- 결정: `docs/decisions/project_bc_inline.md`, `project_bc_register_fields.md`, `project_int_overflow.md`, `project_eval_order.md`, `project_multi_assign.md`, `project_compiler_limits.md`, `project_stack_ptr_patch.md`, `project_vm_validate.md`, `project_coroutines.md`("취소 구현", "`@deinit` 안의 취소"), `project_error_sets.md`, `project_startup_compile_cost.md`, `project_direction.md`("백엔드").
- 릴리스: `docs/releases/0.4.3.md`, `0.4.4.md`, `0.4.8.md`, `0.4.9.md`, `0.4.13.md`, `0.4.19.md`, `0.5.0.md`, `0.5.10.md`.
- 소스: `src/bc_gen.zig`, `src/bytecode.zig`, `src/chunk.zig`, `src/vm.c`, `src/vm.h`, `src/thread.zig`, `src/debug.zig`.
- 테스트: `src/test/functions/stack_grow_ptr_patch.cy`, `inline_*.cy`, `eval_order.cy`, `src/test/control_flow/multi_assign.cy`, `src/test/core/int_overflow.cy`.
- 이어서 읽을 장: [05. VM 실행 루프](05-vm-runtime.md)(dispatch, `CHECKPOINT`, panic unwind, 스택 성장), [06. 메모리와 ownership](06-memory-ownership.md)(해제 위치 결정, alias exclusivity), [07. 코루틴과 동시성](07-coroutines-concurrency.md)(fiber 스케줄, 취소 의미).
