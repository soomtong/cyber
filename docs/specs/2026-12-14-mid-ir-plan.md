# 중간 IR(MIR) 도입 작업 계획

2026-12-14 작성. 상태: 계획, 미착수. 결정과 근거는 `docs/decisions/project_mid_ir.md`. 시작 시점은 사용자가 정한다. 이 문서의
MIR 꼴과 이름은 제안이며 0단계에서 확정한다.

## 1. 목표와 비목표

목표

1. 트리 IR과 바이트코드 사이에 CFG 기반 중간 IR(MIR)을 둔다.
2. 흐름에 민감한 검사(초기화 · 이동 · drop 위치 · 빌림 수명)를 MIR 위 데이터 흐름 분석으로 옮긴다. 루프는 고정점으로 다룬다.
   텍스트 판정(`countNames`, `codeText`, `followedByBreak`)과 IR 꼴 대조(`deepRef`)를 걷어낸다.
3. bc_gen의 최적화(인라인, 레지스터 필드, 오프셋 접기)를 MIR 패스로 옮겨 코드 생성과 분리한다.
4. 미리 컴파일한 바이트코드(`project_precompiled_bytecode.md`)와 JIT 관문(`project_jit_gate.md`)이 열렸을 때 쓸 수 있는 안정된
   입력을 만든다.

비목표

- MLIR · LLVM 등 외부 컴파일러 인프라 의존.
- 1 · 2단계에서 언어 의미 · 진단 문구를 바꾸는 것.
- 컴파일 타임 실행(`cte.zig`, AST 직접 평가)과 VM(`vm.c`) 구조 변경.
- 새 백엔드(JIT · 네이티브). MIR은 그 입력이 될 수 있을 뿐이다.

## 2. 지금 구조

~~~
AST ─(sema가 타입 검사와 함께 작성)─▶ 트리 IR ─▶ bc_gen.genAll ─▶ 레지스터 바이트코드 ─▶ vm.c
                                       │           (compiler.zig, `bcgen.genAll(self)`)
                                       └─ 함수 블록(`ir.FuncBlock`) 단위, `c.ir.func_blocks`
~~~

- 트리 IR: `src/ir.zig`(961줄). 문장 27종(`mainBlock` `funcBlock` `declare_local` `discard` `block` `pop_locals` `if_block`
  `switch_stmt` `loop_block` `forRangeStmt` `yield` `await_` `breakpoint` `suspend_` `ret` `ret_gen` `break_` `continue_` `trap`
  `set_local` `set_ret` `setCaptured` `set_field` `set_global` `set_deref` `release` `nop_label`), 식 70종(산술 · 비교 ·
  캐스트, `and_op` · `or_op` · `case_cond`, `call` · `call_ptr` · `call_union` · `call_trait`, `retain` · `lift` · `lambda` ·
  `captured`, `gen_next` · `gen_end` · `fiber_resume`, `unwrap_nz` · `address_of` · `deref` 등).
- 코드 생성: `src/bc_gen.zig`(4,507줄). 목적지 제약(`Cstr`)과 결과(`GenValue`)로 트리를 내려가며 레지스터를 잡는다. 인라인
  (`can_inline` · `inline_cost_fits` · `inline_sites`), `fold_rec_offset`, cancel pad 생성(`ByteCodeBuffer.cancel_table`), 디버그
  심볼, 재배치를 함께 한다.
- 흐름 분석: sema 안. 이동은 `sema_move.zig`(1,130줄), 빌림은 `sema_borrow.zig`(2,130줄) · `sema_alias.zig`(2,533줄), 갈래 이동은
  `Chunk.branch_moves` · `joinBranchMoves` · `spliceBranchEnd`(`sema_stmt.zig`), 루프 빌림은 `checkLoopOwners` ·
  `loopKeepsHeldBorrow` · `followedByBreak`.
- 소비자 밖의 경로: LSP는 `config.skip_codegen = true`로 sema만 돈다(`src/lsp/server.zig`). `cte.zig`는 AST를 직접 평가한다.

## 3. MIR 꼴(초안)

~~~
Body (함수 · 제너레이터 · 람다 · main 블록 하나)
  locals:  [Local]       // 매개변수, 사용자 지역, 임시. 타입, NoCopy · 관리형 · 빌림 표시, 소스 노드
  blocks:  [Block]       // entry = 0
Block
  stmts:   [Stmt]
  term:    Terminator
Place     = Local + [Proj]           // Proj: field(offset, type) | index(operand) | deref
Operand   = copy Place | move Place | const
Rvalue    = use Operand | binop/unop(타입별: add · fadd · cmp …) | cast 계열(trunc · zext · sext · f2i · i2f · bitcast)
          | borrow(kind: & · && · raw, Place) | aggregate(init · init_case · init_zero) | closure(func, captures)
          | string | func_ptr | global
Stmt      = assign(Place, Rvalue) | retain(Place) | drop(Place) | storage_live(Local) | storage_dead(Local) | nop(label)
Terminator= goto(B) | switch(Operand, [(값, B)], otherwise B) | return
          | call(dest Place, callee, [Operand], next B, cancel ?B)
          | suspend(kind: yield · await · suspend, value ?Operand, resume B, cancel ?B)
          | unreachable(trap) | panic(msg)
모든 Stmt · Terminator는 소스 노드(*ast.Node)를 가진다 → 진단 위치 · 디버그 심볼 · inline_sites.
~~~

설계 원칙

- SSA가 아니다. place 기반이라 빌림 검사가 자리(지역 · 필드 · 원소) 단위로 되고, 바이트코드 레지스터 슬롯과 거의 1:1이다.
- 수명 표시는 `storage_live` · `storage_dead`(트리 IR의 `block` · `pop_locals`가 하던 일). 소멸은 `drop`, 참조 계수는
  `retain` · `drop`.
- `call`의 `cancel` 간선이 지금의 cancel pad(호출 지점별 정리 코드)를 표현한다. 정리 코드가 블록으로 보이므로 drop 정리
  (drop elaboration) 패스가 갈래 · 취소 경로를 같은 방식으로 다룬다.
- 제너레이터 · fiber의 멈춤 지점(`yield` · `await_` · `suspend_`)은 terminator다. 프레임 배치는 1단계에서 지금과 같게 둔다.
- 평가 순서는 lowering이 임시 지역으로 고정한다(`project_eval_order.md`의 왼쪽에서 오른쪽, `seqFlush`).

트리 IR → MIR 대응(주요)

| 트리 IR | MIR |
| --- | --- |
| `if_block` · `switch_stmt` · `case_cond` · `and_op` · `or_op` | `switch` terminator와 블록 |
| `loop_block` · `forRangeStmt` · `break_` · `continue_` | CFG 간선. 루프 머리로 가는 간선이 back-edge |
| `block` · `pop_locals` | `storage_dead` + `drop` |
| `declare_local` · `set_local` · `set_field` · `set_deref` · `set_global` · `setCaptured` | `assign`(place) |
| `release` · `retain` | `drop` · `retain` |
| `ret` · `ret_gen` · `set_ret` | 반환 place에 `assign` 뒤 `return` |
| `yield` · `await_` · `suspend_` · `gen_next` · `fiber_resume` | `suspend` · `call` terminator |
| `trap` | `unreachable` |
| `call*` | `call` terminator(`cancel` 간선은 cancel pad가 필요한 지점만) |

## 4. 단계

단계마다: 서브에이전트 코드 리뷰를 받아 반영하고, `task verify`(16단계)를 통과시키고, 이 문서와 `project_mid_ir.md`에 절을
더한다. 사용자에게 보이는 변화가 생기는 단계(3 · 4)는 `docs/releases/unreleased.md` · `docs/docs.md`에도 남긴다.

### 0단계: 준비 (동작 변화 없음)

1. 기준선 측정: `use os` + `print(1)`, `print(1)`, `cyber compile` 큰 예제 2개의 컴파일 시간, `src/test/bench/`(fib · for ·
   string · heap · alloc · fiber)의 본문 시간. hyperfine, ReleaseSafe. 결과를 이 문서에 적는다.
2. bc_gen을 둘로 나눈다. 방출기(op 쓰기, 재배치, 디버그 심볼, `cancel_table`, `inline_sites`, 타입 준비 · vtable)와 트리 순회.
   1단계의 MIR → 바이트코드 생성기가 방출기를 함께 쓴다.
3. 바이트코드 정규화 덤프 도구: 함수별로 명령과 피연산자를 레지스터 번호 · 절대 주소를 지운 형태로 찍는다
   (`debug.dumpBytecode`, REPL `.bc`를 바탕으로). 1 · 2단계에서 생성 결과를 비교하는 데 쓴다.
4. MIR 데이터 모델(`src/mir.zig`), 출력기(디버그용 텍스트 덤프), 검증기(블록마다 terminator 하나, 지역의 타입 일치, 도달
   가능성, 선언 전 사용 없음).
5. 열린 질문 7절의 1 · 2를 정한다.

완료 기준: 테스트 · verify 통과, 기준선 기록, bc_gen 분리 뒤 벤치 · 컴파일 시간 변화 ±2% 안.

### 1단계: MIR 경유 코드 생성 (`-Dmir` 뒤, 기본 꺼짐)

1. `src/mir_lower.zig`: 트리 IR의 함수 블록 하나를 Body 하나로. 닿은 함수만 내린다(core · std 본문은 지금처럼 닿을 때만,
   `project_startup_compile_cost.md`). `FuncBlock.skip`은 건너뛴다.
2. `src/mir_bc.zig`: MIR → 바이트코드. 블록 배치는 역후위 순서(RPO)로 해서 루프 back-edge가 역방향 `JUMP`가 되게 한다
   (interrupt · fuel 검사점이 역방향 `JUMP`와 `CALL`에 있다). 레지스터는 지역 슬롯 그대로, 임시는 지금 bc_gen과 같은 방식.
3. `compiler.zig`의 `bcgen.genAll` 자리에서 빌드 옵션으로 갈라 둔다. 테스트는 `task test` 두 번(기본 · `-Dmir`).
4. 차이 조사: 정규화 덤프로 함수별 명령 수를 비교하고, 늘어난 곳은 원인을 적는다.

완료 기준(기본으로 켜는 조건)

- behavior · lib · trace 테스트 모두 통과, 누수 0.
- 스택 트레이스 · panic 위치 · `inline_sites` 일치(trace 테스트).
- 벤치 본문 시간 ±3% 안, 컴파일 시간 증가가 예산 안(5절).
- 그 뒤 기본으로 켜고, 한 릴리스 뒤 트리 IR → 바이트코드 경로를 지운다.

### 2단계: 최적화를 MIR 패스로

1. 인라인: `bc_gen`의 `can_inline` · `inline_cost_fits` 조건을 MIR 패스로 옮긴다. 인라인한 본문의 노드는 호출 지점으로 기록하는
   규칙(`project_bc_inline.md` 5번)을 지킨다.
2. 스칼라 치환(SROA): 레지스터에 놓인 레코드의 필드를 슬롯으로(`project_bc_register_fields.md`, `fold_rec_offset`).
3. 복사 전파, 상수 접기(바이트코드 단계 몫), 죽은 블록 · 빈 블록 정리, 점프 이어 붙이기.
4. bc_gen 쪽 같은 최적화 코드를 지운다.

완료 기준: 벤치 본문 시간이 1단계보다 같거나 낫고, 컴파일 시간이 예산 안. 바이트코드 생성기에 최적화 분기가 남지 않는다.

### 3단계: 데이터 흐름 틀, 초기화 · 이동, drop 정리

1. 데이터 흐름 틀(`src/mir_dataflow.zig`): 전진 · 역방향, 비트셋 격자, 루프 고정점, 블록 단위 전이 함수.
2. 분석: 활성(liveness), 초기화 여부(maybe-init), 이동 여부(maybe-moved, place 단위로 부분 이동 포함 `project_partial_move.md`).
3. drop 정리 패스: 합류 지점의 maybe-moved 집합으로 간선에 `drop`을 넣는다. 지금의 `branch_moves` · `joinBranchMoves` ·
   `spliceBranchEnd`와 반복 본문 · `switch` · `if` 언랩 갈래 처리가 이 패스 하나로 모인다.
4. shadow 모드: sema의 이동 검사와 MIR 검사를 함께 돌려 진단(문구 · 위치)이 다른 경우를 모은다. 대상은 behavior 테스트 전체와
   저장소 `.cy` 전체(N-46 때 1,639개 비교와 같은 방식).
5. 바꾸기: 차이가 의도한 개선뿐이면 MIR 검사를 기본으로 하고 sema 쪽 장치를 지운다. 'was moved at L:C …' 같은 문구는 그대로다.
6. 마지막 사용: 버퍼 재사용(`project_last_use.md` B)의 판정을 텍스트 세기 대신 활성 분석으로.
7. LSP: `skip_codegen`이어도 MIR lowering과 검사는 돈다(바이트코드 생성만 건너뜀).

완료 기준: 진단 차이 목록이 비거나 사용자가 승인한 개선뿐, 컴파일 시간 예산 안, `countNames`의 이동 · 재사용 쪽 호출이 없어짐.

### 4단계: 빌림 검사를 MIR로 (비어휘적 수명)

1. 대출(loan) 집합과 영역을 프로그램 지점 집합으로 두는 NLL 꼴. 루프 back-edge는 고정점으로 다룬다(N-46이 버린 안을 정식으로).
2. 쓰기 · 무효화 검사를 place 경로로(`&` · `&&`의 구분, `project_borrow_mutability.md`).
3. 함수 경계: `scope` 함수가 돌려주는 빌림(`project_alias_exclusivity.md`)은 서명 요약으로 둔다. 범위는 0단계 조사 뒤 정한다.
4. 실행 시간 검사(전역 · `^T` 뒤 자리, `project_alias_exclusivity.md`)는 그대로 두고, 정적으로 증명되는 곳의 표시를 줄이는 것은
   별도 항목으로 남긴다.
5. shadow 모드 → 바꾸기(3단계와 같은 절차). 걷어낼 대상: `checkLoopOwners` · `loopKeepsHeldBorrow` · `followedByBreak` ·
   `countNames` · `codeText`, `deepRef`의 꼴 대조.
6. 등록부 재검토: N-56 · N-61(`[]T` 사본 · 슬라이스의 버퍼 공유)은 설계 문제라 MIR만으로 닫히지 않는다. MIR의 place 정밀도로
   무엇이 가능해지는지 따로 적는다.

완료 기준: behavior 테스트의 빌림 오류 시험이 같은 문구 · 위치로 통과, 리뷰용 재현(등록부 N-항목의 재현 파일)이 막힘, 오탐 목록
(`project_borrow_model.md` "남은 오탐")이 줄어듦, 텍스트 판정 함수가 소스에 없음.

### 5단계: 후속 소비자 (각각 별도 결정)

- 미리 컴파일한 바이트코드 · 캐시(`project_precompiled_bytecode.md`): 캐시 단위를 절대 주소가 있는 바이트코드 대신 MIR로 할지
  비교한다.
- 빌드 때만 도는 최적화(`-O`): 도달하지 않는 함수 제거, mov 사슬 합치기.
- JIT 관문(`project_jit_gate.md`)이 열리면 MIR을 입력 후보로 함께 본다.

## 5. 시작 비용 예산

- 기준: 0단계 측정값. `use os` + `print(1)`(2026-12 HANDOFF 기준 8.6 ms)와 `print(1)`.
- 1단계: 컴파일 시간 증가 5% 이하. 넘으면 기본으로 켜지 않고 원인(할당, 블록 수, 중복 순회)을 줄인다.
- 3 · 4단계: 분석이 더해지는 만큼 sema에서 빠지는 일이 있으므로 단계 전 대비 증가 5% 이하. 사용자 소스가 큰 경우(`cyber compile`
  큰 예제)를 함께 본다.
- 방법: Body마다 arena, 블록 · 지역 배열은 연속 메모리, 비트셋은 지역 수에 맞춘 고정 폭. 닿은 함수만 내린다.

## 6. 위험

| 위험 | 대응 |
| --- | --- |
| 진단 문구 · 위치가 바뀌어 시험 · 문서 · 에이전트 안내가 어긋남 | shadow 모드에서 문구 · 위치를 비교하고, 노드를 MIR에 그대로 싣는다 |
| 검사점 배치가 바뀌어 fuel 소비 · interrupt 반응이 달라짐 | RPO 배치, 루프 back-edge는 역방향 `JUMP`. `vm_interrupt` 시험과 fuel 시험을 단계마다 |
| 제너레이터 · fiber · cancel pad 경로의 정리 순서가 바뀜 | 소멸 순서를 로그로 비교하는 기존 시험(`memory/move_branch.cy` 등)과 `fiber` 벤치 · 시험 |
| REPL `persist_main`의 지역 이월 | main 블록 lowering에서 이월 지역을 매개변수처럼 다룬다. REPL 시험 |
| 함수 본문 크기 한계(점프 오프셋, 지역 256, `project_compiler_limits.md`) | MIR → 바이트코드에서 같은 검사와 같은 오류 문구 |
| 두 경로를 오래 함께 유지(옛 JIT · C 백엔드가 썩은 이유) | 단계마다 기본 전환 뒤 한 릴리스 안에 옛 경로 삭제. 새 opcode는 MIR 경로에만 |
| 1.0 전 언어 변경이 계속됨 | 1 · 2단계는 의미를 바꾸지 않으므로 언어 작업과 병행 가능. 3 · 4단계는 빌림 규칙 변경과 겹치지 않게 일정 조율 |

## 7. 열린 질문

1. 코드 이름: `mir`(Rust MIR · Makarov MIR과 겹침) 또는 다른 이름.
2. 트리 IR을 계속 sema 안에서 만들지, sema가 끝난 뒤 따로 만들지. 1단계는 지금처럼 둔다.
3. 이동 검사의 오류 보고를 sema에 남길지(전진 검사라 지금도 정확함), 전부 MIR로 옮길지.
4. `scope` 함수 경계의 빌림 요약 형식(4단계).
5. MIR을 캐시 · 배포 단위로 쓸지(5단계, `project_precompiled_bytecode.md`).
6. `-Dmir` 기간 동안 CI(`project_fork_release_ci.md`)에서 두 경로를 모두 돌릴지.
