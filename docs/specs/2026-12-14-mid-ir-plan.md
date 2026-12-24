# 중간 IR(MIR) 도입 작업 계획

2026-12-14 작성. 상태: 0단계 끝, 1단계 · 2단계 인라인과 복사 전파 끝, 2026-12-18에 기본 경로가 됨(트리 경로는 `-Dmir=false`, 8절 "기본 전환"), 같은 날 wasm32도 덮음. 남은 1단계 일은 4절 "1단계 마감 마일스톤" M1 ~ M5. 결정과 근거는 `docs/decisions/project_mid_ir.md`.
코드 이름은 `mir`로 정했다(7절 1). MIR 꼴은 `src/mir.zig`가 기준이고 3절은 그 요약이다.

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
Body (함수 · 제너레이터 · 람다 · main 블록 하나, arena 하나)
  locals:  [Local]       // 0 = 반환값, 이어서 매개변수, 람다는 그 뒤에 closure. 타입, NoCopy · 관리형 · 빌림 표시, 소스 노드
  blocks:  [Block]       // entry = 0
Block
  stmts:   [Stmt]
  term:    Terminator
Place     = Local + [Proj]           // Proj: field(offset, type) | index(Local) | deref | variant(case, type) | captured(idx, type)
Operand   = copy Place | move Place | const(type, bits)
Rvalue    = use Operand | binop · unop(타입별: add · fadd · is_zero …) | compare(cond) | cast 계열(trunc · zext · sext · f2i · i2f · bitcast · cast)
          | borrow(kind: & · && · raw, Place) | aggregate(init · init_case · init_zero) | closure(func, captures)
          | string | func_ptr | func_union | global_addr | lift | trait_obj | undef
Stmt      = assign(Place, Rvalue) | retain(Place) | intrinsic(dest ?Place, kind, [Operand]) | nop(label) | breakpoint
Mark      = storage_live(Local) | storage_dead(Local), 놓인 자리 at(그 앞의 문장 번호)   // 블록의 문장 목록 밖에 따로
Cancel    = none | keep | pad(B)     // sema_call.CancelPad: 없음, 프레임이 끝까지 돎, 정리 블록
Terminator= goto(B) | switch(Operand, [(값, B)], otherwise B) | return | return_gen(gen_t, next_t, deinit ?B) | cancel_return
          | call(dest ?Place, callee, [Operand], next B, cancel Cancel)       // dest는 next 간선에서만 쓰인다
          | drop(Place, deinit, next B, cancel Cancel)                        // 소멸자가 이 프레임 아래에서 돈다
          | suspend(kind: yield · await · suspend, value ?Operand, resume B, cancel Cancel, end, ret_opt_t, deinit ?B)
          | unreachable(trap) | panic(msg)
모든 Stmt · Terminator는 소스 노드(*ast.Node)와 인라인 site 번호(없으면 no_inline)를 가진다 → 진단 위치 · 디버그 심볼 · inline_sites.
전역은 place가 아니라 global_addr로 주소를 얻어 deref로 읽고 쓴다(지금 bc_gen과 같은 꼴).
~~~

설계 원칙

- SSA가 아니다. place 기반이라 빌림 검사가 자리(지역 · 필드 · 원소) 단위로 되고, 바이트코드 레지스터 슬롯과 거의 1:1이다.
- 수명 표시는 `storage_live` · `storage_dead`(트리 IR의 `block` · `pop_locals`가 하던 일). 소멸은 `drop`, 참조 계수는
  `retain` · `drop`. 표시는 블록마다 문장과 따로 둔다(`Block.marks`, 2단계 "컴파일 시간 셋째"): 몸체의 2/3가 표시라 문장만 보는
  패스가 건너뛰는 비용이 컸다. 출력기는 예전처럼 문장 사이에 섞어 찍는다.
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

### 1단계: MIR 경유 코드 생성 (`-Dmir` 뒤, 2026-12-18부터 기본)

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

1단계 마감 마일스톤(2026-12-18 추가). 기본 전환과 wasm32 덮기 뒤 남은 일을 순서대로 둔다. M1 ~ M3은 동작을 바꾸지 않고(예제
정규화 바이트코드가 같아야 함) 트리 삭제 전에 한다. M5가 2단계 4번("bc_gen 쪽 같은 최적화 코드를 지운다")도 끝낸다.

- M1 공용 부분 꺼내기: 코드 생성 드라이버(`genAll` · `genChunkInner`, 함수마다 MIR 먼저 · 트리 대체)를 `src/codegen.zig`로, 인라인
  정책(`can_inline` · `has_inline_attr` · 비용 세기 · 한도 상수 · `stmts_end_in_never`)을 `src/inline_policy.zig`로. MIR이
  `bc_gen.zig`를 코드로 부르지 않게 한다. 트리 전용 상태(`InlineCtx`, `CancelSite`, `inline_cost_fits`)는 트리에 남긴다.
- M2 방출기 정리: `bc_emit.zig`에서 트리의 레지스터 할당 층(`Cstr` · `GenValue` · `selectReg` · `pop_temp_value` · `reserve_reg` ·
  블록 · 호출 마무리)을 트리 쪽 파일로 옮겨, `bc_emit.zig`에는 두 경로가 함께 쓰는 방출(명령 인코딩, 프레임 · 호출, 포인터 배치,
  vtable, 준비 · 마무리)만 남긴다.
- M3 명세 주석: MIR 코드의 주석이 트리 함수(`bc_gen.gen_x`와 같게)를 명세로 가리키는 곳을 규칙 자체나 결정 문서로 바꾼다.
- M4 남은 대체 덮기: `functions/call_large_struct_frame.cy`의 두 함수('large operand before a call', 큰 값 인자를 호출 칸에 바로
  평가). 이것까지 하면 네이티브 · wasm32 모두 대체 0.
- M4c 프레임 격차: MIR이 생성 중 프레임 한도를 넘으면 그 함수의 출력을 되돌리고 트리로 만든다(`mir_bc.Snapshot`, 2026-12-18).
  트리가 받는 프로그램은 그대로 받지만, 트리가 없으면 이 함수들은 'too large'다. 남은 꼴: 덮이지 않는 포인터 임시(`&global`,
  `o.?`의 `unwrap_addr`, 주소 잡힌 지역)가 호출을 가로질러 칸 배치를 깨는 것, `?Big`으로 감싼 호출 결과(`init_case`), 인라인을
  막은 뒤의 전역 큰 인자. `-v compile`의 'frame too large'로 센다. M5 전에 0으로.
- M4b 코퍼스 밖 미지원 갈래: 코퍼스 대체가 0이어도 `mir_lower`에는 `error.MirUnsupported`가 111곳 남는다(2026-12-18). 트리가
  없으면 이것은 대체가 아니라 컴파일 실패다. 갈래마다 sema가 막아 닿지 않는 것은 `error.Unexpected`(또는 assert)로, 사용자
  프로그램이 닿는 것은 덮고 시험을 더한다. 확인은 `-v compile`의 'stays on the tree IR' 0과 문서 · 다른 저장소의 `.cy`.
- M5 트리 삭제(MIR을 기본으로 한 릴리스가 나간 뒤): `bc_gen.zig`의 트리 순회와 M2에서 옮긴 할당 층, `-Dmir` · `cy.UseMir`, verify
  17단계, 시험의 `test_config.mir` 조건, `-Dmir=false` 언급 문서. 7절 6(CI 두 경로)도 함께 닫힌다.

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
  - 조정(2026-12-18, 사용자 결정): 기본으로 켜는 조건을 startup(`use os` + `print(1)`, `print(1)`) +10% 이하로 바꿨다. 2단계까지 한
    뒤 startup +9%, `cyber compile` 큰 예제 +26 ~ +37%였고, 더 든 시간이 내리기 · 배정 · 합치기 · 방출에 고루 퍼져 미세 최적화로는
    5%에 닿지 않는다(8절 "기본 전환"). 대신 본문 시간 이득(for −9%, heap −10%)과 트리 경로 삭제를 얻는다. 3 · 4단계의 예산(단계 전
    대비 5%)은 그대로다.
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

1. ~~코드 이름~~: `mir`로 정함(사용자, 2026-12-14). 내부 이름이라 Rust MIR · Makarov MIR과의 겹침은 문제 삼지 않는다.
2. ~~트리 IR을 만드는 자리~~: 1 · 2단계는 지금처럼 sema 안에서 만든다(2026-12-14). MIR lowering은 트리 IR만 읽으므로 이
   선택과 무관하다. 3단계(이동 검사 이전)를 시작할 때 sema에서 빠지는 일을 보고 다시 묻는다.
3. 이동 검사의 오류 보고를 sema에 남길지(전진 검사라 지금도 정확함), 전부 MIR로 옮길지.
4. `scope` 함수 경계의 빌림 요약 형식(4단계).
5. MIR을 캐시 · 배포 단위로 쓸지(5단계, `project_precompiled_bytecode.md`).
6. ~~`-Dmir` 기간 동안 CI(`project_fork_release_ci.md`)에서 두 경로를 모두 돌릴지~~: M5에서 트리를 지워 닫힘(2026-12-20).

## 8. 진행 기록

### 0단계 (2026-12-14)

측정 환경: M1 Max, ReleaseSafe, `src/tools/bench_baseline.sh <cyber> <out>`(hyperfine `-N -w 3 -r 30`, 본문 시간은
`time:` 중앙값 15회, alloc 5회). 기준 커밋 `5bb595b6`.

| 항목 | 기준선 `5bb595b6` | bc_gen 분리 뒤 |
| --- | --- | --- |
| `print(1)` | 8.0 ± 0.7 ms | 8.1 ± 0.9 ms |
| `use os` + `print(1)` | 9.6 ± 0.4 ms | 9.7 ± 0.5 ms |
| `cyber compile examples/port_scanner.cy` | 25.1 ± 1.0 ms | 25.2 ± 1.0 ms |
| `cyber compile examples/fmt.cy` | 23.9 ± 0.8 ms | 24.4 ± 1.1 ms |
| fib · for · string/index | 21.1 · 27.8 · 54.7 ms | 21.0 · 27.7 · 54.6 ms |
| heap · alloc · fiber | 20.1 · 542.6 · 20.2 ms | 20.0 · 545.1 · 19.7 ms |

분리 뒤 차이는 모두 σ 안이다. 67개 예제의 정규화 바이트코드가 분리 전과 같으므로(아래 3) 생성 코드 차이는 없다.

1. 기준선: 위 표. `use os` + `print(1)`은 HANDOFF의 8.6 ms보다 크게 나왔는데, 같은 날 두 번 잰 값(9.7 · 9.6 ms)이
   일정해서 기준선은 이 표로 한다. 비교는 늘 같은 세션에서 두 바이너리를 번갈아 잰다.
2. bc_gen 분리: `src/bc_emit.zig`(약 1,500줄)가 방출기다. 레지스터 · 프레임(`Proc` · `Block` · `reserve_reg` · `pop_regs`),
   포인터 배치(`ptr_layout_builder` · `ptr_table`), 호출 · 반환(`beginCall` · `endCall` · `pushCall`), 재배치, 함수 심볼 ·
   vtable, 그리고 `genAll`의 앞뒤(`prepareAll` · `finishChunk` · `finishAll`). `bc_gen.zig`(약 3,100줄)는 트리 순회와 그에
   묶인 것(인라인 `InlineCtx`, cancel pad 재생 `CancelSite` · `gen_cancel_pads`, `pushRelease`)만 남는다. cancel pad는 지금
   트리 IR 문장을 다시 생성하는 방식이라 트리 쪽에 두었다. MIR에서는 `cancel` 간선의 블록이 된다.
3. 정규화 덤프: `src/tools/bc_norm.py`. `cyber compile` 출력에서 pc, 레지스터 번호, 점프 대상, 함수 id, 9자리 이상의 상수
   (주소 · 해시)를 지우고 함수 이름으로 묶는다. `norm` · `count` · `diff OLD NEW`. 디버그 빌드는 `.nops` · `.trap`을 더
   내므로 같은 최적화 모드끼리 비교한다.
4. MIR 모델: `src/mir.zig`. `Body`(arena), `Local`(0은 반환값, 이어서 매개변수), `Place` · `Proj` · `Operand` · `Rvalue` ·
   `Stmt` · `Terminator`, `reversePostorder`, 텍스트 출력 `write`, 검증기 `verify`(모양, 타입, 도달 가능성, 저장소가 살아
   있는지의 전진 must 분석을 고정점까지). 시험은 `src/lib_test/mir.zig`(`task test:lib FILTER=MIR`).
5. 열린 질문 1 · 2를 정했다(7절).

Fable 리뷰(2026-12-14)를 반영한 것: 블록 배치 `mir.layout`(첫 후속이 바로 뒤, cancel pad · deinit 블록은 본문 뒤, 지금
`gen_cancel_pads`와 같은 자리), `is_zero`는 `bool`, cancel 세 상태(`none` · `keep` · `pad`)와 `cancel_return`, 모델 공백
(closure 지역 · `captured` · `variant` 투영, `global_addr` · `lift` · `trait_obj` · `func_union` · `undef`, `breakpoint`,
`return_gen`, yield의 `end` · `ret_opt_t` · `deinit`, 인라인 site 번호), `bc_norm.py`의 같은 이름 함수 구분 · 레지스터 재번호 ·
함수 안 점프 번호, `finishChunk`가 트리 IR 대신 함수 목록을 받음.

1단계로 넘긴 것

- 방출기 경계에 남은 트리 쪽 의존: `reserve_reg`가 `c.inline_ctx`를 읽고, `reserveFuncSlots` · `pushFuncBlockCommon`이
  `ir.FuncParam`을 받는다. cancel site 스냅샷과 `cancel_table` · `inline_sites` 기록이 `bc_gen`에 있다. `mir_bc`를 쓸 때 쪼갠다.
- 검증기가 보지 않는 것: 호출 인자와 서명, `switch`의 값 타입 · 중복, `field`의 offset 범위, 반환 때 남은 live 지역. 타입
  검사가 포인터 동일성이라 트리 IR이 타입이 다른 대입을 내는 곳이 있으면 lowering 초기에 드러난다.
- `index` 투영은 지역만 받는다. 상수 인덱스는 임시가 필요하다. vector 밖의 인덱싱은 지금처럼 호출로 남는다.
- 덤프가 피연산자를 찍지 않는 op(`mov_n` · `const_32` · `fn_vm` · `imod` · `i2f`)는 정규화 비교로 보이지 않는다.

### 1단계 (2026-12-14 시작, 진행 중)

첫 조각: `-Dmir` 빌드 옵션(`cy.UseMir`), `src/mir_lower.zig`(트리 IR → MIR), `src/mir_bc.zig`(MIR → 바이트코드).
`bc_gen.genFuncBlock`이 함수마다 MIR을 먼저 시도하고, lowering이 덮지 못하면 그 함수만 트리 경로로 생성한다. 함수의
머리 · 꼬리(id 헤더, 매개변수, `chk_stk`, 프레임 크기 패치)는 `emit.beginFunc` · `emit.endFunc`로 옮겨 두 경로가 함께 쓴다.

덮는 범위

- 함수 본문만(main 블록 · 람다 · 제너레이터 제외). 반환값 · 매개변수 · 지역 · 임시가 모두 스칼라(`bool`, 정수, 실수)인 것.
- 문장: `declare_local` · `set_local` · `set_ret` · `ret` · `discard` · `if_block` · `loop_block` · `forRangeStmt`(`step_by` 포함) ·
  `block` · `break_` · `continue_` · `pop_locals` · `trap` · `nop_label`.
- 식: 지역, 상수, 스칼라 산술 · 비트 · 비교(`cmp`, `binary_op`의 `==` · `!=` · `**` · `^`), 단항, 캐스트(`trunc` · `zext` ·
  `sext` · `f2i` · `i2f` · `bitcast`, 실행 시간 검사 없는 `cast`), 사용자 · 호스트 함수의 직접 호출.
- cancel pad: 호출의 `cancel` 간선. pad 문장을 그 지점의 지역 대응으로 한 번 내리고(머리 · 지역 대응이 같으면 공유), pad의
  `ret`은 `cancel_return`. `bc_gen.gen_cancel_pads`처럼 본문 뒤에 놓고 `cancel_table`에 pc 순으로 넣는다. `.keep`도 같다.
- 트리 경로가 인라인할 호출(`bc_gen.can_inline`)이 있는 함수는 트리 경로에 남긴다. MIR에 인라인이 생기는 2단계까지 성능을
  잃지 않으려는 것이다.

lowering의 규칙

- 트리 IR 지역 id는 `pop_locals` · 블록 끝에서 돌려받는 슬롯이라, 스택(`ir_locals`)으로 MIR 지역에 대응한다.
  `declare_local`마다 새 MIR 지역이다.
- 블록 끝, `pop_locals`, `break` · `continue`가 떠나는 지역에 `storage_dead`를 둔다. 임시는 그 문장 끝까지 산다(`if` 조건의
  임시는 두 후속 블록 머리에서 끝난다).
- `break` · `continue`의 `block_offset`은 트리 생성기의 `pushBlock` 깊이(함수, `if` · `switch` 갈래, 루프, `block`)와 같은
  scope 스택의 위치다. 루프 출구는 첫 `break`에서 만든다(`break` 없는 루프 뒤는 도달하지 않는다).
- `ret` · `break` · `continue` · `trap` 뒤의 같은 목록 문장은 내리지 않는다(트리 경로는 죽은 코드로 생성했다).
- `if !x`는 `x`를 거짓으로 시험한다(`switch x [0 => then]`, 바이트코드는 `jump_t`). `if`의 본문이 첫 후속이라 `mir.layout`이
  바로 뒤에 놓는다.
- 범위 `for`의 카운터 증가는 넘침 없는 `wadd`(트리 경로의 `add_i16`), `step_by`는 `wsub` · `ult`로 남은 거리를 잰다.

바이트코드 생성(`mir_bc`)

- 레지스터: 반환값 0, 매개변수는 호출 규약 자리. 다른 지역은 매개변수 뒤에서 저장소 수명의 간섭으로 배정한다. 블록 머리의
  may-live 집합(전진 합집합, 고정점)에서 같은 지점에 함께 살 수 있는 쌍을 간섭으로 두고, 지역 순서대로 이웃이 쓰지 않는 가장
  낮은 레지스터를 고른다.
- 지역 위: 명령에 필요한 상수의 임시 레지스터, 호출 프레임(반환값, 호출 정보 4칸, 인자). 호스트 함수 호출의 오류 집합
  검사(`push_chk_err_set`)도 같다. 버리는 호출도 반환 칸을 잡는다(피호출자가 `base` 아래에 쓴다).
- 블록 배치는 `mir.layout`. 다음 블록으로 가는 `goto`는 점프가 없다. 앞으로 가는 점프는 대상이 놓일 때 고치고, 뒤로 가는
  것은 역방향 `jump`(검사점). `jump_t` · `jump_f`는 앞으로만 가므로 뒤쪽 대상은 반대 시험으로 역방향 `jump`를 건너뛴다.
- 상수 오른쪽 피연산자의 `add` · `wadd`는 `add_i16`(`_ovf`), `and_`는 `and_64`. 비교 · 나눗셈의 폭 확장은 트리 경로처럼
  피연산자 레지스터에서 제자리로.
- trace 빌드는 내린 몸체마다 `mir.verify`를 돌려 문제가 있으면 MIR 덤프와 함께 panic한다. `-v`로 실행하면 트리 경로에 남은
  함수와 그 미지원 사유(reason, 덮지 못한 첫 트리 IR 노드)를 찍는다.

확인(2026-12-14, Debug)

- `zig build test -Dmir`: behavior 1,570개 · trace · lsp · cli 시험 통과. lib 시험 하나("Bytecode inlining of functions with
  loops.")가 실패해서 인라인할 호출이 있는 함수를 트리 경로에 남기게 했다.
- 67개 예제의 정규화 바이트코드: 코드가 달라진 함수는 예제마다 10 ~ 54개이고, 명령 수는 모든 예제에서 줄었다(죽은 `ret` · `trap`,
  범위 `for`의 카운터 복사가 빠짐).

Fable 리뷰(2026-12-14)를 반영한 것

- 상수 적재: `const_32`는 아래 32비트만 쓴다(`const_16`은 칸 전체에 0으로 넓혀 씀, 2026-12-18 바로잡음). 64비트 타입(`r64` 등)의 65536 이상은 `const_64`로(값이 아니라
  타입 크기로 고른다). 고치기 전에는 `r64` 덧셈이 위 32비트에 쓰레기를 남겼다.
- 상수 오른쪽 `add`의 `add_i16`: 트리 경로처럼 64비트 상수만. `i8`의 -1(`const8` 255)이 즉시값 +255가 되어 거짓
  'Integer overflow.'가 났다.
- 넘침 검사 · 실수 폭 · `asr` 폭은 결과 타입으로, 확장 폭은 피연산자 타입으로(트리 경로와 같은 기준).
- `f64` `**`는 받지 않는다(트리 경로에도 opcode가 없다). `if` 본문을 가리키는 `break`는 받지 않는다(종결자 없는 블록이 됨).
- cancel pad: pad 안의 호출은 `.keep`(트리 경로의 `cancel_replay_keeps`), pad 안의 `nop_label`은 건너뜀, pad가 지역을 덮어써도
  지역 대응을 내용째 되돌린다.
- 시험: 인라인되는 작은 함수는 호출 지점에서 트리 IR로 펼쳐지므로 MIR 코드가 실행되지 않는다. 매개변수를 9개로 두어 인라인을
  막은 `src/test/functions/call_no_inline_scalar.cy`를 더했다. MIR 코드를 넓게 실행하려면 인라인을 끄는 시험 옵션이 필요하다.
- 남긴 우려: 블록 배치가 달라 아주 큰 함수에서 'Function body too large'가 한쪽에서만 날 수 있다. 포인터 지역을 덮을 때
  `add_mul_i16`(넘침 검사 없음)과 결과 타입이 다른 `add`를 다시 본다.

두 번째 조각(2026-12-14): `switch`, 포인터 지역, 원소 주소, `-Dno-inline`

- `-Dno-inline`(`cy.NoInline`): `bc_gen.can_inline`이 늘 거짓이라 작은 함수도 자기 코드를 실행한다. `zig build test -Dmir -Dno-inline`이
  MIR 코드를 넓게 돈다. 인라인을 검사하는 lib 시험 셋은 이 옵션에서 건너뛴다. 이전 조각이 더한 `functions/call_no_inline_scalar.cy`는
  behavior 목록(`behavior_test.zig`)에 빠져 있어서 이번에 등록했다.
- `switch_stmt`: 조건마다 그 문장(`CaseCond.body_head`)을 내리고 값을 시험해 일치는 `match` 블록(조건의 임시를 끝냄)을 거쳐 본문으로,
  어긋남은 다음 조건으로 간다. `fallthrough` 갈래의 일치는 다음 본문으로 모은다. 갈래 본문은 scope 하나(`break` 깊이 계산에 들어감).
  `else` 뒤 갈래는 실행되지 않아 내리지 않는다. `else`로 가는 `fallthrough`와 마지막 갈래의 `fallthrough`는 트리 경로에 남긴다.
  `and` · `or`는 sema가 이미 `if` · `block` · `break`로 풀어 두어 따로 할 일이 없었다.
- 포인터 지역(`&T` · `&&T` · `Ptr[T]`, 8바이트): `address_of`(지역) → `borrow`(`addr`), `&p.*` → `p`, `deref` → place `p.*`(`load`),
  `set_deref` → `p.* = v`(`store`, 포인터를 먼저 평가). `(&x).*`는 `x`. 포인터 산술 · 비교 · 단항은 받지 않는다(트리 경로).
  `switch`의 제어 값이 `&T` 지역(`control`)이라, 스칼라 `switch`도 이것이 있어야 덮인다.
- 호출 지점의 포인터 배치(`mir_bc.setSiteLayout`): 호출마다 `ptr_layout_builder`를 매개변수(`beginFunc`가 표시) + 그 지점에서 저장소가
  살아 있을 수 있는 지역(블록 머리 may-live 집합에서 문장을 따라 갱신)으로 다시 만든다. 레지스터를 나누는 지역은 서로 살아 있는
  구간이 겹치지 않으므로 한 지점에서 한쪽만 표시된다. 포인터 배치를 끄면 `functions/stack_grow_local_borrow.cy`가 해제된 스택을
  읽어 깨지는 것으로 시험이 스택 이동을 겪는지 확인했다.
- `offset` rvalue: `a + i * k`(0 < k ≤ 65535, `mul` 또는 넘침 없는 `imul`)는 넘침 검사 없는 `add_mul_i16` 하나(`bc_gen.gen_add`).
  처음에는 `add_ovf`로 내려 트리 경로와 의미가 달랐다(`Ptr.+`).

Fable 리뷰(2026-12-14)를 반영한 것

- `p.* = f()`: 호출 결과는 지역에만 쓰므로 임시를 거친다(`placeReg` assert였음).
- 호출 인자의 평가 순서: 트리 경로는 인자를 차례로 슬롯에 복사해, 지역 인자는 뒤 인자가 실행되기 전에 읽힌다. MIR은 지역을
  place로 넘겨 호출 직전에 읽었다(`two(x, setp(&&x, 7))`가 7003 대 1003). 코드를 실행할 수 있는 인자 앞의 지역은 임시로 복사한다.
  이항 연산(`x + setp(&&x, 7)`)은 트리 경로도 늦게 읽으므로 그대로다.
- `&p.*`의 타입이 `p`와 다를 때(`&&T` · `Ptr[T]` → `&T`, `switch p.*`의 제어 값)는 `bitcast`.
- 좁은 제어 값의 범위 갈래는 `cmp`의 두 피연산자 타입이 달라(`i8`과 `int` 상수) 트리 경로에 남긴다.
- 포인터 배치: cancel pad의 시작 pc에도 항목을 둔다(취소된 프레임이 그 pc에서 기다림, `gen_cancel_pads`). 호출 프레임의 인자
  슬롯도 표시한다(호스트 함수는 자기 배치가 없음). 배치는 호출마다 늘 다시 만든다(이전 호출의 인자 표시가 남지 않게).
- `isScalar`는 `^T`(계수되는 포인터)를 받지 않는다.
- 회귀 시험 `functions/call_ptr_place_order.cy`. 리뷰가 찾은 트리 경로의 기존 버그 둘은 등록부 N-62 · N-63.

확인(Debug, 예제 셋 `fmt` · `port_scanner` · `collatz`, `-Dmir` 인라인 켬)

- 트리 경로에 남는 미지원 사유: 반환 타입 1,021 → 745, 매개변수 타입 727 → 157. 다음은 인라인할 호출 308, `field` 191, 지역 선언 121,
  `lift` 69.
- 정규화 바이트코드 명령 수: 28,295 → 28,241 · 32,005 → 31,930 · 8,044 → 8,002. 늘어난 함수는 `Ptr[T].+`(+2, 캐스트 임시의 `mov`
  두 개, 아래 3)와 `int.umul` 등 캐스트 함수뿐이다.

세 번째 조각(2026-12-14): 정리가 필요 없는 구조체

- 값 타입(`mir_lower.isValue`): 스칼라, 또는 관리되지 않고(`isManaged` 아님, `drop`이 없음) 복사 생성자가 없으며 필드가 모두 값
  타입인 구조체. 반환값 · 매개변수 · 지역 · 임시 · 호출 인자와 결과에 쓴다. 옵션 · choice · 문자열 · `^T`는 아직 트리 경로.
- place(`lowerPlace`): 지역, place의 `field`, `p.*`(포인터 place 또는 포인터를 담은 임시), `(&x).*`는 `x`. 포인터 뒤의 필드는
  `p.*.f`(`bc_gen.fold_rec_offset`과 같음). 마지막 `deref` 뒤 필드 오프셋 합이 65535를 넘으면 트리 경로.
  다른 식은 임시에 계산해 그 임시가 place다. `set_field`는 받는 쪽 place를 먼저 만들고 값을 계산한다(`gen_set_field`).
- `init`(구조체만)은 `aggregate.init`, `init_zero`는 `aggregate.init_zero`(주소로 `memsetz`).
- 바이트코드(`mir_bc.locate`): 지역은 구조체를 메모리 배치 그대로 레지스터에 두므로, 레지스터 경계에 놓이고 크기가 8의 배수인
  필드는 레지스터 `base + offset / 8`이다(`bc_gen.local_field_reg`). 다른 필드는 지역의 `addr`를 임시 레지스터에 두고
  `load` · `store`, `p.*`와 그 필드는 포인터 레지스터로 `load` · `store`(오프셋 포함).
- `init`의 생성(`genInit`): 피연산자를 모두 읽은 뒤에 필드를 쓴다. 목적지 레지스터와 겹치는 피연산자(`s = {x=s.y, y=s.x}`)는
  임시로 복사한다. 필드가 모두 레지스터 단위면 레지스터로 옮기고(상수는 필드 자리에 바로), 아니면 `addr` 뒤
  `push_struct_init_to`(빈틈은 0으로).
- 평가 순서: 호출과 `init`의 피연산자는 `lowerArgs`가 같은 규칙으로 내린다. 코드를 실행할 수 있는 피연산자 앞에서 place를 읽는
  피연산자(지역, 필드, `p.*`)는 임시로 복사한다(`two(s.x, setx(&&s, 7))`, `{x=s.x, y=setx(&&s, 7)}`).
- 값 넘기기 대입 접기(`mir_bc.forwardLen`): 임시에 값을 만든 바로 다음 대입이 그 임시를 옮기기만 하면(`b = move a`, 같은 크기의
  `b = bitcast move a`, 이어진 사슬도) 값을 마지막 place에 바로 만든다. 트리 경로가 `bitcast` 너머로 목적지를 넘기는 것과 같다
  (`gen_bitcast`). 값의 타입은 처음 임시의 것이라 넘침 검사 폭이 바뀌지 않는다.
- `offset` rvalue에 결과 타입을 두고, 밑과 인덱스의 8바이트 재해석(`as[int] self.ptr`)은 벗겨 낸다(`stripBitcast`). 둘이 없으면
  `[]T.@index_addr`가 명령 3개 늘었다.
- 시험 `functions/call_struct_places.cy`.

Fable 리뷰(2026-12-14)를 반영한 것

- 받는 쪽 포인터를 읽는 시점: `h.p.n = seth(&&h, b)`(`seth`가 `h.p`를 바꿈)에서 MIR은 `h.p`를 오른쪽 값보다 먼저 임시에 읽었고,
  트리 경로는 저장할 때 레지스터에서 읽는다(`gen_set_field`, `gen_set_deref`). 포인터가 place(지역, 필드, `p.*`)이면 임시를 만들지
  않고 place 안에 `deref`를 둔다(`lowerDerefOf`). 그래서 `deref`는 투영의 어디에나 올 수 있고, `mir_bc.locate`가 레지스터에 있는
  포인터는 그 자리를, 메모리에 있는 포인터는 임시 레지스터에 읽어 쓴다. `h.p.n += x`는 옛 포인터에서 읽고 새 포인터에 쓴다
  (트리 경로와 같음). 트리 경로의 인라인 몸체는 또 다르게 읽는다(등록부 N-64).
- 리뷰의 나머지 시험(무작위 구조체 프로그램 300개, 패킹 필드, 포인터 뒤 필드, init 겹침, 평가 순서, 스택 이동)은 일치했다.

확인(Debug, `-Dmir` 인라인 켬)

- 예제 셋 `fmt` · `port_scanner` · `collatz`에서 트리 경로에 남는 미지원 사유: 반환 타입 745 → 676, 매개변수 타입 157 → 84, `field`
  191 → 0. 인라인할 호출 308 → 447(더 깊이 내려가서 만나는 것), `call` 73, `bitcast` 49, 지역 선언 46.
- 67개 예제의 정규화 바이트코드(직전 `-Dmir` 대비, 예제별 합): 913,249 → 908,520(-4,729). 늘어난 함수는 17개(+1 ~ +3)이고 모두
  호출 지점이다. 인자를 임시에 계산한 뒤 인자 칸으로 `mov`하고(트리 경로는 칸에 바로 계산), 호출 결과를 임시로 옮긴 뒤 쓴다
  (`Frac.+`, `IpAddr.<`, `@destruct[^Dyn[T]]`). 아래 3.

네 번째 조각(2026-12-14): 관리되는 값

- 덮는 타입(`mir_lower.isValue`): 스칼라, `^T`, 구조체 전부(정리가 필요하거나 복사 생성자가 있어도). 트리 IR이 소유권을 이미 드러내
  두었다(`release` 문, `retain` 식, 소멸자 · 복사 생성자 호출). 그래서 MIR의 복사 · 이동은 비트 복사이고, 필드 타입은 그 필드를 읽는
  자리(`lowerOperand`)에서만 본다. 옵션 · choice · `Result` · 벡터 · 함수 값은 아직 트리 경로.
- `drop`을 문장에서 terminator로 옮겼다(Rust MIR의 `Drop`처럼). 마지막 `release`는 소멸자를 이 프레임 아래에서 부르는 호출이고,
  스크립트 코드인 소멸자(`sema_call.destructMayRunScript`)는 fiber를 멈출 수 있어 cancel pad 간선이 필요하다. 바이트코드는
  `bc_gen.pushRelease`와 같다(`release` · 인자 `mov` · `call`, 호출 지점의 포인터 배치). pad 안의 `drop`은 `.keep`.
- `retain`(식) → 값을 place에 만든 뒤 `retain` 문. `string`(`str` 리터럴, 0 끝 포인터), `lift`(`new` + `store`), `undef`(코드 없음),
  같은 크기 값의 `bitcast`, `&x.f`(투영 있는 place의 `borrow`, `mir_bc.genAddressOf`: 레지스터 정렬이면 `addr` 하나, 아니면
  `add_i16`).
- `str` 내장 함수(`dtor_str` · `cmp_str` · `copy_str`, `bc_gen.genCallIntrinsic`)는 프레임도 스크립트 코드도 없어 terminator가 아닌
  문장 `intrinsic`이다. 버리는 `copy_str`은 내리지 않는다(트리 경로와 같음).
- `-v` 진단에 타입 이름을 붙였다(`return type str`, `call result Option[int]`).
- 시험 `functions/call_managed_values.cy`.

확인(Debug, `-Dmir` 인라인 켬)

- 예제 셋 `fmt` · `port_scanner` · `collatz`에서 트리 경로에 남는 미지원 사유: 반환 타입 `^T` 147 · `str` 119 · `Slice` 102, 매개변수 `str`
  45, `str` 내장 97이 0이 됐다. 남은 것은 인라인할 호출 707, 반환 타입 `Result` 94 · 옵션 43 · 벡터 34, `init` 77(옵션 · choice),
  `lift` 70, 옵션 지역 51, `bitcast` 27.
- 예제의 정규화 바이트코드(트리 경로 대비): `fmt` 28,295 → 28,126, `collatz` 8,044 → 7,943, `word_count` 11,718 → 11,595. 늘어난
  함수는 호출 인자 · 결과의 `mov`(아래 3). 문자열 인자는 `mov_3`이 되어 함수마다 +1 ~ +2.

Fable 리뷰(2026-12-14, 네 번째 조각)를 반영한 것

- 시험 1,213개와 무작위 프로그램 약 900개(관리 값, 스크립트 `@deinit`, fiber 취소 섞음)를 두 경로로 비교해 MIR 쪽 정합성 차이는
  없었다. 트리 경로에도 있는 fiber 취소 버그 셋은 등록부 N-65 · N-66 · N-67.
- 프레임 한도 회귀: 트리 경로에서 컴파일되는 함수가 MIR에서 'The function's locals and temporaries are too large'. 고친 것 둘.
  - `lift(init)`는 구조체 임시를 거치지 않고 상자에 바로 만든다(`aggregate.box`, `mir_bc.genInitBox`). 필드를 먼저 계산한 뒤
    `new`를 하므로 필드 계산 중 취소되어도 상자가 새지 않는다(트리 경로는 N-67).
  - scratch와 호출 프레임이 늘 모든 지역 위(`top`)에서 시작했다. 이제 그 지점에서 저장소가 살아 있을 수 있는 지역 위
    (`mir_bc.liveTop`)에서 시작한다. 끝난 지역의 레지스터는 덮어써도 된다(트리 경로가 끝난 임시를 다시 쓰는 것과 같음).
    `-Dno-inline` 예제의 프레임 합: `fmt` 19,164 → 16,412, `collatz` 5,952 → 5,817.
- 버려지는 `cmp_str`은 내리지 않는다. `intrinsic`의 결과는 늘 지역이다(`lowerInto`가 투영 있는 place는 임시로 돌린다).

다섯 번째 조각(2026-12-14): 옵션 · choice · `Result`

- 덮는 타입에 옵션 · choice · `Result`를 더했다(비트로 옮김). `?^T`처럼 none이 0인 옵션은 한 레지스터이고, 그 `none`은 상수다.
- `init`(태그 + `init_case`, `none`은 페이로드가 `voidv`)은 `aggregate.init_case`. 필드는 `bc_gen.gen_init_to`처럼 태그(타입의
  첫 필드)와 오프셋 8의 페이로드(경우의 타입)다. 페이로드 읽기는 `field` 1번 + `case`로 오고, 그 필드의 타입은 읽는 경우의 타입이다.
  `case`는 그 필드 place 그대로(`bc_gen.gen_case`). `variant` 투영은 아직 쓰지 않는다(바이트코드가 같아서).
- `.?`: none이 0인 옵션은 `cast.unwrap_nz`(같은 비트, none이면 panic), 다른 것은 새 rvalue `unwrap_addr`(태그를 검사한 페이로드
  주소, `bc_gen.genUnwrapAddr`). `?^T` 지역의 끝은 `drop?`(`release_opt`).
- `lowerInto`: 트리 IR이 같은 비트의 다른 타입 값을 place에 줄 때(`n := @copy(&opt)`, `?^T` → `^T`) 임시를 거쳐 `bitcast`. 레지스터
  수가 다르면 트리 경로.
- 시험 `functions/call_union_values.cy`.

확인(Debug): `-Dmir -Dno-inline`에서 예제 셋 `fmt` · `port_scanner` · `collatz`의 함수 약 1,900개 중 트리 경로에 남는 것은 약 330개.
미지원 사유는 벡터 지역 · 반환 87, `binary_op` 36, `extern` 호출 26, 함수 포인터 24, `init` 17, `deref` 17, `call` 16.

Fable 리뷰(2026-12-14, 다섯 번째 조각과 `liveTop`)를 반영한 것

- 실행 결과가 다른 경우는 없었다(무작위 프로그램 475개, `liveTop`에 "쓰는 지역은 그 지점에 살아 있다" 단언을 넣은 컴파일 1,670개).
- 프레임 한도 회귀의 남은 경우: `lowerArgs`가 평가 순서를 지키려고 앞의 place 피연산자를 통째로 임시에 복사해서, 큰 구조체 인자
  셋 뒤에 호출 인자가 오면(`f(b, c, d, one())`) 프레임이 65535를 넘었다. 트리 경로는 인자 칸에 바로 복사한다. 64레지스터가 넘는
  복사가 필요한 함수는 트리 경로에 남긴다(`max_ordered_copy_regs`). 칸에 바로 복사하는 것은 아래 3. 예제 셋에서 걸리는 함수는 없다.

여섯 번째 조각(2026-12-14): 벡터, enum, 포인터 비교, `-> never`

- 벡터(`[N]T`)를 덮는 타입에 더했다. `init`은 원소마다 `elem_size * i` 오프셋의 필드로(`bc_gen.gen_init_to`의 `.vector`), 남는
  뒤쪽은 빈틈과 함께 0으로. `store`의 오프셋이 16비트라 65535바이트를 넘는 벡터는 트리 경로. 원소 읽기 · 쓰기는 이미
  `@index_addr` 호출과 `p.*`로 덮였다. `mir_bc.initFields`는 필드 목록을 `Gen`의 버퍼에 만든다.
- enum은 스칼라(8바이트). `==` · `!=`는 `bc_emit.pushCmp`가 받는 타입(enum, 포인터: `^T`는 같은 객체인지)까지.
- `-> never` 함수(끝이 `trap`이나 돌아오지 않는 호출).
- `-v` 진단에 `binary_op`의 연산자와 타입을 붙였다(`equal_equal Ptr`).
- 시험 `functions/call_vector_values.cy`, `call_union_values.cy`에 enum · 포인터 비교.

확인(Debug, `-Dmir -Dno-inline`): 예제 셋에서 트리 경로에 남는 것 약 150개. 미지원 사유는 `extern` 호출 32, `deref` 17, 함수 포인터
24, `discard` 11, 함수 값 6, `await` · `fiber_resume` 12.

측정(2026-12-14, `da798426`, M1 Max, ReleaseSafe, 같은 세션에서 트리 → MIR → 트리 순)

| 항목 | 트리 | `-Dmir` | 트리(다시) |
| --- | --- | --- | --- |
| `print(1)` | 7.24 ms | 7.12 | 6.96 |
| `use os` + `print(1)` | 9.34 | 9.32 | 8.96 |
| `cyber compile` port_scanner | 24.01 | 24.49 | 23.28 |
| `cyber compile` fmt | 22.73 | 23.38 | 22.05 |
| fib · for · string · heap · alloc · fiber 본문 | 20.68 · 27.06 · 53.50 · 19.79 · 531.2 · 19.23 | 20.59 · 27.19 · 53.52 · 19.78 · 529.9 · 19.22 | |

- 본문 시간은 ±1% 안. 시작 비용은 차이 없음. `cyber compile`은 +2 ~ +6%로 예산(5%) 언저리.
- 인라인을 끈 두 빌드끼리는 fmt 21.3 → 26.4 ms(+24%): 인라인 켠 빌드는 인라인할 호출이 있는 함수가 트리 경로에 남아 MIR의
  비용이 덜 보인다. 계측(fmt, `-Dno-inline`): 함수 생성 전체가 트리 2.6 ms 대 MIR 약 7 ms(내리기 1.5, 레지스터 배정 2.0, 나머지
  생성 3.4). 2단계에서 인라인이 MIR로 오면 이 비용이 그대로 드러난다.
- 바로 고친 것(26.4 → 24.9 ms): 탐욕 배정의 안정 정렬(`std.mem.sort`, 블록 정렬의 `memset`)을 불안정 정렬로, `liveTop`은 scratch를
  처음 잡을 때만, 호출 지점 포인터 배치는 마지막 표시 뒤를 잘라 해시 키를 짧게.
- 남은 비용(프로파일, MIR 경로 616 샘플 중): 레지스터 배정 154(블록 순서, 비트셋 할당 · 합집합), 내리기 176(문장 · 블록 배열
  추가, cancel pad 다시 내리기), 호출 지점 포인터 배치 해시(`get_uniq_ptr_layout`) 99, 블록 배치 27. 줄일 방법: 비트셋을 함수 하나의
  arena 한 덩어리로, 간섭 그래프 대신 블록 순서 위 구간 배정(선형 주사), 지점 배치는 직전 지점과 같으면 다시 해시하지 않기, MIR 몸체
  arena를 함수 사이에 재사용. 1단계 완료 기준(컴파일 시간 예산)을 넘으므로 기본으로 켜기 전에 해야 한다.
- 시도해서 효과가 없던 것: 몸체와 생성기의 함수별 메모리를 Compiler의 arena 하나에 모으고 함수마다 `reset(.retain_capacity)`
  (24.9 → 24.9 ms). 할당자가 mimalloc이라 할당은 병목이 아니다. 남은 비용은 패스 수(내리기, 저장소 고정점, 간섭, 블록 순서 두 번,
  생성)라 패스를 합치거나 간섭 그래프를 없애는 쪽이어야 한다.

컴파일 시간 줄이기(2026-12-15)

- 레지스터 배정을 간섭 그래프 + 탐욕 색칠에서 배치 순서 위의 선형 주사로 바꿨다. 지역마다 살아 있을 수 있는 첫 지점과 마지막
  지점(블록 시작의 may-live 집합, `storage_live` · `storage_dead`, 블록 끝)으로 구간을 만들고, 시작 순으로 겹치는 구간이 쓰지 않는
  가장 낮은 레지스터를 준다. 배치 끝의 cancel pad까지 구간을 늘리면 프레임 합이 8% 커져서, pad에서 살아 있는 본체 지역은 본체
  구간만 쓰고(pad로 가는 호출 지점마다 살아 있으므로) pad에서 생긴 지역만 그 지역들을 피한다(`pinned`). 예제 67개의 프레임 합
  47,372 → 47,364. trace 빌드는 지점마다 살아 있을 수 있는 지역들의 레지스터가 겹치지 않는지 단언한다(pad에서는 둘 다 본체
  지역인 쌍은 빼고: 한 pad를 쓰는 호출 지점들은 서로 다른 임시를 가질 수 있고, pad는 모든 지점에서 살아 있는 것만 쓴다).
- 데이터 흐름도 배치 순서로 돌려 블록 순서 계산을 한 번 줄였고, 비트셋은 한 덩어리 할당, 지역 크기와 스택 포인터 여부
  (`may_hold_stack_ptr`)는 지역마다 한 번 구해 호출 지점 포인터 배치가 포인터 없는 지역을 건너뛴다.
- ReleaseSafe에서 `Allocator.alloc` · `free`는 메모리를 무늬로 채운다(내리기 비용의 23%가 `memset`). 블록 · 지역 · 문장 배열을
  첫 용량 16 · 32 · 8에서 두 배씩 키운다.
- 결과(인라인 끈 빌드끼리, 트리 대비): fmt 21.4 → 24.9 ms(+16.5%)이던 것이 24.2 ms(+13.0%), port_scanner +20.9% → +17.9%.
  바이트코드 명령 수는 같다. 남은 MIR 비용(프로파일, fmt 500회): 내리기 약 765, 블록 생성 · 호출 약 500, 배정 줄어든 뒤 확인 필요.
- 함수 사이 재사용(같은 날, 두 번째): 함수 698개(fmt)의 몸체는 평균 블록 10 · 지역 11 · 문장 28개라 함수마다의 고정 비용이
  컸다(내리기의 39%가 `mem.Allocator`). ReleaseSafe의 `alloc` · `free` · `clearRetainingCapacity`는 메모리를 무늬로 채운다.
  - `Compiler.mir_cache`(`mir_bc.Cache`): body(블록 · 지역 목록, 블록마다의 문장 목록은 `reset`이 `spare`로 돌려 다음 블록이 씀),
    Lowerer 목록(`mir_lower.Lists`), 생성기 배열, 블록 순서 임시(`mir.OrderScratch`)를 다음 함수가 다시 쓴다. `genAll` 끝에 푼다.
    비우기는 `items.len = 0`.
  - 배정: 구간 정렬을 없앴다. 지점을 차례로 지나며 처음 닿은 순서가 곧 시작 순서다(블록 시작에서는 지역 번호 순, trace 빌드가
    단언). 고정점은 배치 순서상 뒤로 가는 간선의 집합이 바뀔 때만 한 라운드를 더 돈다(앞으로 가는 변화는 같은 라운드에서 받음).
  - `p.*`의 투영은 정적 슬라이스.
  - 결과(인라인 끈 ReleaseSafe 빌드끼리, 트리 대비): `cyber compile` fmt +15.3% → +10.9%(21.2 → 23.5 ms), 실행(덤프 없음)
    fmt +14.1% → +11.5%(18.8 → 20.8 ms). 예제 67개의 정규화 바이트코드는 같다. 배정 660 → 418 샘플.
  - 남은 MIR 고유 비용(프로파일, fmt 500회): 내리기 약 530(고르게 퍼짐), 배정 약 420(데이터 흐름 · 구간 약 270, 블록 순서 72),
    호출 지점 포인터 배치를 지점마다 처음부터 만드는 `setSiteLayout` 약 150. 생성 자체는 트리 경로와 비슷하다. MIR는 `mov`를 약
    2,700개 더 낸다(fmt 명령 23,438 → 25,203, 호출 인자 · 결과의 임시 경유, 아래 "남은 것" 3). 할당 줄이기는 한계에 왔고, 5%에는
    패스를 줄여야 한다: 내리기가 지역의 구간을 바로 내기(구조화된 트리 IR이라 대부분 고정점이 필요 없음), 지점 배치를 직전
    지점과의 차이로, 인자 칸 합치기.
  - 시도해서 효과가 없던 것: 호출 지점 포인터 배치를 직전 지점과의 차이(끝난 지역은 지우고 새로 산 지역만 표시)로 고치기.
    trace 빌드의 처음부터 만든 배치와의 대조는 모두 맞았지만 fmt 실행 시간이 같았다(22.1 → 22.1 ms). 호출 사이에 바뀌는 것이 대부분
    인자 하나를 담는 짧은 임시라 다시 표시할 양이 줄지 않는다. 되돌렸다. Fable 리뷰(무작위 프로그램 61개, 코퍼스 일부)는 버그
    없음, 권고대로 trace 빌드가 `order_at`의 빈칸을 읽지 않는지 단언한다.

- 세 번째(2026-12-15): 고정점의 라운드가 구간도 만든다(뒤로 가는 간선이 바뀌면 그 라운드의 구간을 버리고 다시). 구조화된
  내리기는 루프 몸체의 지역을 뒤로 가는 간선 전에 끝내므로 거의 늘 한 라운드다. pad 찾기는 곁 코드 블록에서만. 바이트코드는
  같고, fmt `cyber compile`(인라인 끈 빌드끼리) +11.0% → +10.4%. 인라인 켠 기본 빌드끼리는 22.2 → 22.8 ms(+2.8%)로 예산 안이다.
  포인터가 없는 함수의 지점 배치 건너뛰기는 효과가 없었다(거의 모든 함수에 `&Self` 같은 스택 포인터가 있다).

일곱 번째 조각(2026-12-15): 함수 값

- 덮는 타입에 함수 포인터(`fn(...)`, `func_ptr`)와 함수 union(`Func[...]`, 계수됨)을 더했다. `release` · `retain`은 `^T`와
  함수 union(`mir_lower.isCounted`)을 같게 다룬다(`release`는 객체 포인터 하나를 다루는 같은 명령).
- 호출: `call_ptr`(extern 시그니처는 디스패치 함수를 거쳐 트리 경로) · `call_union` → `Callee.ptr` · `func_union`. callee는 인자보다
  먼저 평가된다(`lowerArgs`에 맨 앞 피연산자로 넣어 같은 평가 순서 규칙). 바이트코드는 반환 칸, 호출 정보 3칸 뒤 callee 칸에
  함수 값, 그 뒤 인자(`emit.beginCall`의 `hasCalleeValue`). 결과를 쓰면 `chk_err_set` 동적 검사(`emit.push_chk_err_set_dyn_reg`).
- 값 만들기: `func_ptr`(`emit.gen_funcptr2`), 함수 포인터를 union으로 싸는 `func`(`fn_union`). 람다(클로저)는 아직 트리 경로.
- 시험 `functions/call_func_values.cy`.
- 예제 셋 `fmt` · `port_scanner` · `collatz`(`-Dmir -Dno-inline`)에서 트리 경로에 남는 것 약 150 → 115. 미지원 사유는 `extern` 호출 32,
  `deref` 17, `discard` 13, 람다 6, `await` · `fiber_resume` 12.
- Fable 리뷰(차등 시험 8개, `src/test` 약 1,500개를 두 경로로): MIR만의 버그 없음. 두 경로 공통의 기존 버그 하나는 등록부 N-76
  (callee인 `Func` 지역을 인자가 바꾸면 use-after-free). 권고대로 검증기가 `.ptr` · `.func_union` 호출의 결과 자리 타입을 callee
  시그니처의 반환 타입과 대조한다. 결과를 쓰는 호출이 반환 칸에서 `mov`로 옮기는 프레임 증가(+2)는 아래 "남은 것" 3.

여덟 번째 조각(2026-12-15): 재해석 읽기, 주소의 `bitcast`, 버리는 `!void`

- 원시 포인터를 다른 타입으로 읽는 `deref`(`@copy` · `@destruct` · `@eq`가 `as[Ptr] p`를 `Raw`로 읽음): `p.*` 뒤에 오프셋 0 필드
  투영(읽는 타입)을 붙인다. `mir_bc.locate`가 포인터 + 오프셋 읽기로 낸다(`bc_gen.gen_deref`는 읽는 타입으로 `load`).
- `&(as[T] x)`는 `x`의 주소(`bc_gen.genAddressOf2`의 `bitcast` 갈래).
- 크기 0인 필드 · `case`를 버리는 문장(`step(n)!`처럼 `!void`를 풀고 버림)은 접힌 레코드의 뿌리만 평가한다(`gen_field`의
  `fold_rec_offset`). `-v` 진단은 버리는 식의 종류와 타입, `deref`는 포인터 타입을 붙인다.
- 예제 셋에서 트리 경로에 남는 것 약 115 → 90. 미지원 사유는 `extern` 호출 32, 람다 6, `await` · `fiber_resume` 12, 전역 6, 그 밖에 작은 것들.

아홉 번째 조각(2026-12-15): `extern` 호출과 extern 함수 포인터

- `extern` 함수(`.extern_` · `.vm_extern_variant`) 호출은 사용자 함수 호출과 같은 `call` terminator다. 바이트코드는 트리 경로처럼
  `emit.pushCall`(재배치를 단 `call_host`)이고 오류 집합 검사는 없다(`hostFunc`만).
- extern 함수 포인터 호출은 새 callee `extern_ptr`. 디스패치 함수(`emit.ensureExternFuncPtrDispatch`)가 포인터를 첫 인자로 받으므로
  `base + 4`에 포인터, 그 뒤에 인자를 둔다(`bc_gen.genCallExternPtr`). 트리 경로와 달리 지점의 포인터 배치를 남긴다(직접 extern 호출과
  같게). 검증기는 결과 자리 타입을 함수 포인터 시그니처의 반환 타입과 대조한다.
- `cyber -v`의 실행 추적이 디스패치 `call_host`에서 panic하던 것(`bytecode.write_inst`가 선언된 호스트 함수만 찾음)을 고쳤다. 두
  경로 공통, 추적 출력만의 결함.
- Fable 리뷰: MIR만의 버그 없음. 두 경로 공통의 기존 결함 N-77(extern 콜백 안 VM 스택 성장 crash) · N-78(본문 있는 `#[extern]`
  함수의 직접 호출이 메시지 없는 EvalError) 등록. extern 포인터 호출의 지점 포인터 배치는 N-77 때문에 실행으로 확인하지 못했다.
- 시험: `ffi/ffi.cy` 끝의 `call_externs`(직접 · 포인터 · 콜백 인자 · void 호출), `ffi/variadic.cy` 끝의 `fmt_pair`(가변 인자 변형).
- 예제 셋에서 트리 경로에 남는 것 83 → 52. 미지원 사유는 람다 6, `await` · `fiber_resume` 12, 전역 6, `field` 5, `init` 4,
  `declare_local void` 4, `call result void` 4 등.

열 번째 조각(2026-12-15): 전역

- 전역 읽기(`global`) · 쓰기(`set_global`) · 필드(`H.x`, `H.y = v`) · `&G`. `global_addr` rvalue를 `Ptr[void]` 임시에 넣고, 그
  pointee를 오프셋 0의 필드(전역 값 타입)로 읽고 쓴다(`mir_lower.globalPlace`). 트리 경로처럼 주소를 먼저, 값을 나중에
  계산한다. 주소 명령(관리 값 전역은 spawn 스레드에서 panic하는 `global_addr`, 그 밖에는 재배치를 단 `const_64`)은
  `bc_emit.pushGlobalAddr`로 옮겨 두 경로가 함께 쓴다(`nops` 꼬리표는 `pushNopLabel`).
- 평가 순서: 지역과 그 필드는 쓰는 자리에서 읽는다(트리 경로도 레지스터를 그 자리에서 읽고, sema가 포인터를 받는 호출 둘레는
  `_seq` 지역으로 순서 짓는다). 전역은 sema가 순서 짓지 않는다. 처음 판은 `H.x + bump()`의 `H.x`를 `bump` 뒤에 읽어 트리 경로와
  결과가 달랐다(102 대 202).
- Fable 리뷰(같은 날)를 반영한 것
  - 이항 연산 · 비교의 왼쪽이 포인터를 거친 자리(전역도 주소를 거친다)이고 오른쪽이 단순 피연산자가 아니면 왼쪽을 먼저 임시에
    읽는다(`lowerLeft`, `lowerArgs`와 같은 규칙). `p.x + chg()`(`chg`가 별칭으로 pointee를 바꿈), `NB.?.v + setbox()`(옛 객체가
    해제됨)가 호출 뒤에 읽혔다. 앞의 것은 이 조각 전부터 있던 MIR 버그다. 피연산자마다 바로 읽게 했더니 fmt 명령이 +229개(인자
    칸에 바로 읽던 것이 임시를 거침)라 이항 연산 · 비교로 좁혔고, 예제 셋의 명령 수는 이 조각 전과 같다.
  - 받는 쪽 포인터: 지역에서 필드 · `p.*`로 닿는 포인터만 저장할 때 읽고, 전역에서 닿는 포인터(`HH.p.x = swap_p()`)는 먼저
    읽는다(`isPlacePath`, 트리 경로 `bc_gen.isPlacePath`와 같음). 처음 판은 이것도 저장할 때 읽었다.
  - 같은 날 트리 경로도 고쳤다(`9fff680f`): 메모리에 있는 받는 쪽 포인터(wasm32의 4바이트 포인터 필드)를 먼저 읽어
    `functions/call_struct_places.cy`가 wasm에서만 실패했다. 규칙은 `project_eval_order.md` "받는 쪽 포인터".
  - 두 경로 공통의 기존 문제는 등록부 N-79(`^T` 전역을 바꾸는 우변의 use-after-free), N-80(`str` 전역 `+`의 왼쪽 읽기 순서).
    트리 경로만의 cancel 누수(`^D{id=susp()}`)는 N-67.
- 시험 `functions/call_globals.cy`(호출 둘레의 읽기 순서, 필드, 구조체 대입, `str` · `?^T` 전역, `&G`, 전역 포인터).
- `src/test` · 예제 전체(`-Dmir -Dno-inline`)에서 `global` · `set_global` 미지원 사유로 남던 함수 147개(고유 이름 기준)가 모두 MIR로 내려간다.

열한 번째 조각(2026-12-15): `void` 값

- `void` 지역 · 매개변수를 받는다. 레지스터가 없는 MIR 지역이다(크기 0, 트리 경로 `bc_gen.gen_void`처럼 칸이 없음).
- `void` 자리에 주는 값은 대입 없이 평가만 한다(`mir_lower.lowerVoid`): 지역 · `voidv` · `undef`는 코드가 없고, 호출은 결과 자리
  없이, `Ptr[void]`의 `p.*`는 포인터만 평가하고, 크기 0인 필드 · `case`는 레코드의 뿌리만. `set_ret`(`void` 함수의
  `return tick()`), `declare_local` · `set_local`이 이 길로 간다. 돌아오지 않는 호출도 `void` 자리에 줄 수 있다(`!void`의
  `r !else panic(..)`).
- `void` 인자(`keep(tick())`처럼 `void`로 인스턴스된 제네릭)는 비트 없는 `void` 상수 피연산자이고 `mir_bc.genCall`이 칸을
  만들지 않는다. `?void` · `!void`의 `init`은 페이로드를 평가만 하고 태그만 쓴다(`lowerInitCase`).
- 이로써 모든 파일에 인스턴스되는 core의 `@send[void]` · `@send_bytes[void]` · `Future[void].@receive`가 MIR로 내려간다.
- 시험 `functions/call_void_values.cy`.
- Fable 리뷰: MIR만의 버그 없음. 반영한 것: `?void` · `!void` `init`의 태그는 상수만(페이로드를 먼저 평가하므로), `void` 필드가 있는
  구조체 `init`의 죽은 `const_16`(`mir_bc.genInit`). 두 경로 공통의 기존 버그 N-81(`void` 호출 인자가 `_seq`로 끌어올린 뒤 인자보다 늦게
  실행, cancel 누수), N-82(`void` 전역의 컴파일러 panic) 등록.
- `src/test` · 예제 전체(`-Dmir -Dno-inline`)에서 트리 경로에 남는 고유 (함수, 미지원 사유) 쌍 390 → 282. `void` 미지원 사유(`declare_local void`,
  `call result void`, `void Ptr`, `?void`의 `init`, `parameter type void`)은 없어졌다. `void` 값을 `p.*` · 필드 · 전역에 대입하는 문장(`set_deref` ·
  `set_field` · `set_global`)은 아직 트리 경로다. 예제 셋에서 트리 경로에 남는 함수 46 → 31.

- 같은 날: `==` · `!=`가 받는 타입을 `bc_emit.pushCmp`에 맞췄다(`error`, 오류 집합 값, `symbol`, 함수 포인터). `test.eq[error]`
  같은 인스턴스와 `fs`의 오류 비교(`write_all_span` · `remove_tree` · `create_dir_all`)가 MIR로 내려간다. 시험은
  `functions/call_union_values.cy` 끝.
  Fable 리뷰는 버그 없음(오류 집합은 늘 64비트 `raw`, `pushCmp`의 제자리 zero-extend는 트리 경로와 같고 묶인 필드는 scratch로 읽음).

열두 번째 조각(2026-12-16): 람다

- 람다 몸체(`userLambda`, 제너레이터 제외)를 내린다. 몸체 종류는 `.lambda`. 지역을 캡처한 람다는 매개변수 바로 뒤에
  클로저 지역(`LocalKind.closure`, 타입은 포인터의 비트인 `r64`)을 두고, 바이트코드에서는 프레임의 callee 칸
  (`cur_proc.closure_local`)이다. `Body.firstFree()`가 반환값 · 매개변수 · 클로저 뒤 첫 지역이라, 레지스터 배정과 trace
  검사가 이 셋을 건너뛴다.
- 캡처한 값(`captured`)은 클로저 지역의 첫 투영 `capN`이다. `mir_bc.locate`가 `captured` 명령으로 scratch 레지스터에 읽고,
  그 뒤 `deref` · 필드는 포인터를 거친 자리로 다룬다. 캡처한 값은 `^T`나 빌림이고 람다 안에서 바뀌지 않으므로(`setCaptured`는
  트리 경로도 생성하지 못함) 평가 순서 규칙에서 지역처럼 다룬다(`isPlacePath`, `isPlainOperand`, `readsPlace`). 검증기는
  `capN`이 클로저의 첫 투영인지, 캡처한 값 자체에 쓰지 않는지 본다(`writes_captured`, 포인터를 거친 쓰기는 됨).
- 람다 값(`lambda` 식): 캡처가 없으면 `func_ptr`, 있으면 `closure` rvalue(`bc_gen.gen_lambda`). 사본 캡처(`^copy(x)`의
  `lift`)는 먼저 임시에 만들어 `move`로, 지역 자체 캡처(`^T` · 빌림)는 `copy`로 넘긴다. `mir_bc.genClosure`는 `move`
  피연산자에 `Heap.owned_capture_bit`를 단다(클로저가 그 참조를 넘겨받음). `pinned`는 rvalue에 둔다.
- 시험 `functions/call_closure_values.cy`(캡처 없는 람다, `^T` · 사본 · 빌림 캡처, 캡처한 값을 인자로, 캡처한 `^T` 구조체의
  필드 읽기 · 쓰기, 루프 · 람다 안의 클로저).
- `src/test` · 예제 전체(`-Dmir -Dno-inline`)에서 람다 미지원 사유(206)가 없어졌고, 트리 경로에 남는 고유 (함수, 미지원 사유) 줄은 282 → 219.
- 생성 코드(인라인 켬, 트리 경로 대비): 예제 셋 fmt 28,265 → 27,638 · port_scanner 31,979 → 31,787 · collatz 8,038 → 7,937.
  함수 union 호출(`call_union`)이 있는 람다 몸체는 명령 1 ~ 3개 늘어난다. 인자 · 결과를 임시를 거쳐 옮기는 아래 3의 `mov`다.
- Fable 리뷰: MIR만의 버그 없음. 트리 경로는 사본이 아닌 캡처의 레지스터를 검사하지 않아 0x8000 이상이면 `owned_capture_bit`로
  읽혀 segfault였다. 두 경로가 `emit.checkCaptureReg`로 같은 컴파일 오류를 낸다(시험 `functions/closure_capture_reg_high_error.cy`).
  공통 기존 버그 N-83 ~ N-85 등록. `setCaptured`를 MIR에 넣을 때는 캡처 값을 지역처럼 다루는 평가 순서 판정을 다시 본다.

열세 번째 조각(2026-12-16): trait 객체와 trait 호출

- trait 객체 타입 `&Dyn[T]`(`borrow_trait`) · `^Dyn[T]`(`ref_trait`)을 값으로 받는다(`isValue`). 16바이트, 레지스터 둘(vtable,
  수신자)이고 비트로 옮긴다. `^Dyn[T]`의 정리는 트리 IR이 `@destruct` 호출로 밝혀 둔다(`sema_local`).
- `trait` 식은 `trait_obj` rvalue(`bc_gen.gen_trait`의 `trait` 명령, vtable 번호는 `gen_vtables`).
- `call_trait`는 `call` terminator의 callee `trait`(`recv`, `vtable_idx`, `ret`). 반환 타입은 callee에서 알 수 없어 callee에 둔다.
  내리기는 함수 값 호출과 같은 `lowerCallValue`라 trait 객체를 먼저, 수신자 뒤 인자를 나중에 평가한다(`args[1..]`, 수신자는 trait
  객체에 있음). 바이트코드는 trait 객체를 callee 칸과 첫 인자 칸(`base + 3`, `base + 4`)에, 인자를 `base + 5`부터 두고
  `call_trait base, idx`, 결과가 있으면 `push_chk_err_set_dyn_reg`(트리 경로와 같음). 검증기는 `recv`가 trait 객체 타입인지, 결과
  자리가 `ret`인지 본다.
- 시험 `functions/call_trait_values.cy`(`&Dyn` · `^Dyn`, 매개변수 · 결과 · 필드 · 리스트의 trait 객체, 구조체 · `str` · `!int` 결과,
  기본 메서드, trait 객체와 인자의 평가 순서).
- `src/test` · 예제 전체(`-Dmir -Dno-inline`)에서 `declare_local Borrow`(trait 기본 메서드의 `self` 등) 미지원 사유가 없어졌다. 예제
  `calculator`의 `Calculator :: @init`은 이제 `^Add{}`(크기 0 구조체의 `lift`)에서 멈춘다.
- 생성 코드(인라인 켬): trait 함수의 늘어난 명령은 아래 3의 `mov`(인자 · 결과를 임시로)뿐이다. 예제 셋 fmt는 27,638 그대로.
- 같은 날 두 경로 공통의 기존 결함 N-86을 고쳤다: 프레임 포인터 배치가 `&Dyn[T]`의 수신자(두 번째 레지스터)를 표시하지 않아 스택이
  옮겨진 뒤 해제된 스택을 가리켰다. `bc_emit.mark_stack_ptr_bytes`가 `borrow_trait`를 표시하고, MIR 호출 지점은 callee 칸의 trait
  객체도 표시한다(`setSiteLayout`의 `trait_obj`, 트리 경로는 `reserve_reg`가 표시). 시험 `functions/trait_borrow_stack_grow.cy`.
- Fable 리뷰: 이 조각이 넣은 MIR 버그 없음. 앞 조각부터 있던 MIR만의 결함 하나를 고쳤다: 호출 지점이 반환 칸을 포인터 배치에 표시하지
  않아, callee가 빌림(`-> scope &int`, `&Dyn[T]`)을 쓴 뒤 그 프레임의 소멸자가 스택을 옮기면 낡은 값을 읽었다(`mir_bc.markSiteSlot`,
  트리 경로는 `reserve_reg`가 표시). 시험 `functions/call_return_borrow_stack_grow.cy`. 두 경로 공통의 기존 결함 N-87(trait 호출의
  인자가 수신자를 쥔 자리를 바꾸면 해제된 객체로 호출) 등록. 스택 이동 뒤 `&Dyn[T]`는 필드 · `?&Dyn` · `!&Dyn` · choice · `[2]&Dyn`
  · fiber 스택 · 클로저 캡처 · cancel pad에서 두 경로 모두 통과했다.

열네 번째 조각(2026-12-16): `cunion`, choice 태그, 크기 0 구조체의 `lift`

- 필드 읽기(`lowerPlace`의 `field`)가 선언 타입과 읽는 타입이 다른 두 경우를 받는다. 트리 경로처럼 읽는 타입으로 읽는다
  (`bc_gen.gen_field`). choice의 태그는 `int`로 선언되고 enum `Tag`로 읽힌다(같은 크기의 스칼라). `cunion`은 필드 하나를
  `void`로 선언하고(`sema_type`) 모든 case를 오프셋 0에서 그 case의 타입으로 읽는다. 이 미지원 사유(`field`, core의 `@destruct` ·
  `@copy` · `@eq`)로 남던 함수가 MIR로 내려간다.
- `cunion` 값(`isValue`)과 그 `init`(`init_case` aggregate, 피연산자는 payload 하나, `initFields`는 오프셋 0의 case,
  나머지는 0으로 채움).
- `^T{}`인 크기 0 구조체(`^Add{}`): 필드는 효과만 평가하고(`lowerVoid`의 `init`), 상자에는 쓸 것이 없다(`initFields`가
  빈 목록). 예제 `calculator`의 `Calculator :: @init`이 내려간다.
- 시험 `types/cunion_values.cy`.
- Fable 리뷰: MIR만의 버그 없음. 두 경로 공통의 기존 결함 N-88 · N-89 등록.
- 크기 0 벡터(`[0]int`, core `**`의 결과, 파일마다 26)와 크기 0 구조체 지역 · 매개변수는 그대로 트리 경로다(열다섯 번째 조각에서
  넓힘).
- 같은 날: 돌아오지 않는 호출을 값 자리에 주는 대입(`x := r !else fail(..)`, `?else usage()`). 자리에는 값이 닿지 않으므로
  호출만 내린다(`lowerInto`, `void` 자리와 같음). 미지원 사유 `set_local`로 남던 예제 `main`(ciphers · shapes 등 29)이 내려간다. 시험
  `functions/call_never_assign.cy`.

열다섯 번째 조각(2026-12-16): 크기 0 값과 한두 개짜리 미지원 사유

- 집계를 새로 했다(`src/test` · 예제 전체, `-Dmir -Dno-inline`, 파일마다 센 수, 트리 경로에 남는 함수 2,790): `fiber_resume`
  1,580 · `await_` 895 · `suspend_` 96 · `gen_next` 64 · `parameter type FnTuple` 54 · `gen_end void` 33 · `return type Vector` 26 ·
  `call of a generator` 16 · `call` 16 · `parameter type Vector` 2 · `large operand before a call` 2 · `equal_equal void` 2 ·
  `unwrap_nz` · `unwrap_addr` · `set_global` · `cmp` 1씩.
- 크기 0 값: `isVoid`가 `void`에 더해 크기 0 구조체 · 벡터(인자 없는 함수의 `FnTuple`, `[0]T`, `[3]void`)를 받는다. 트리 경로처럼
  레지스터가 없고, 자리에 주는 값은 효과만 평가한다(`lowerVoid`, `init`은 크기 0 구조체 · 벡터). 지역 · 매개변수 · 결과 · 호출
  결과 · 필드 대입(`p.e = tick()`) · `p.* =`가 내려간다. `FnTuple`(core `@spawn` · `@new_fiber` · `Scope.start` 등)과 core `**` ·
  `+`의 크기 0 판이 MIR로 간다. 미지원 사유 `call` 16도 같이 없어졌다(`s.start(f, {})`의 크기 0 인자).
- 좁은 정수 `switch`의 범위 case(`cmp`): 왼쪽은 `i8` · `r8` 등, 오른쪽은 `int` 상수다. 트리 경로는 두 레지스터를 왼쪽 폭으로
  늘려 비교하므로(`bc_gen.genCompare`) 상수에 왼쪽 타입을 준다.
- `&n.next.?`(`?^T`의 주소, N-13): 옵션 자리를 읽어 `unwrap_nz`로 `none`을 검사한 뒤 그 자리의 빌림(`bc_gen.genAddressOf2`).
- `^T` 위의 `.!case`(`unwrap_addr`, `res.root.?.!root`): 상자 포인터를 읽기만 한다.
- `void`의 `==` · `!=`: 두 쪽을 평가하고 상수(`emit.pushCmp`).
- 돌아오지 않는 호출로 전역을 초기화(`global foo int = panic('boom')`): 호출만 내린다.
- 진단: 인자 타입(`argument type`)과 끝으로 빠지는 cancel pad(`cancel pad falls through`)에 따로 사유를 적는다(전에는 `call`).
- 시험 `functions/call_empty_values.cy`. 남은 작은 사유는 `large operand before a call`(2단계)과 제너레이터 호출뿐이다.
- 기본 · `-Dmir` · `-Dmir -Dno-inline` 전체 시험 통과(1,601).
- Fable 리뷰: MIR만의 동작 버그 없음. 반영: never 호출로 전역을 초기화하는 갈래가 문장 끝의 `endTemps`를 건너뛰어 임시가 늦게
  죽던 것. 두 경로 공통의 기존 결함 셋을 같이 고침: N-82(크기 0 전역의 컴파일러 panic), N-93(범위 case의 음수 시작, 좁은 정수
  범위 끝값의 잘림). 그 고침의 리뷰가 찾은 `r64` 음수 끝값 회귀도 고침(`r64`는 끝값을 `r64`로 평가).

열여섯 번째 조각(2026-12-16): main 블록

- `mir_lower.lowerMainBlock` · `mir_bc.genMainBlock`(`bc_gen.mainBlock`이 먼저 시도). Body 종류는 `main`, 지역 0은 `void` 반환 칸이고
  매개변수는 없다. 레지스터 0은 트리 경로처럼 비워 둔다(`emit.reserveMainRegs`, 배정의 기준이 1). 몸체 끝과 `return`은 `return_`
  terminator이고 main에서는 `end` 명령을 낸다. main은 취소될 fiber가 아니라 cancel site가 없다(`lowerCancel`이 `none`,
  `bc_gen.push_cancel_site`와 같다).
- REPL(`persist_main`) 이월 지역: sema가 이미 IR로 풀어 둔다(앞 eval의 값은 상수 주소의 `deref`로 초기화, 최상위 지역은
  `@trackMainLocal(name, type, &x)`, 결과는 `@mainResult`). VM은 `end` 뒤에 그 주소를 읽는다. 배정은 storage 구간 기준이고 최상위
  지역은 몸체 끝까지 `storage_dead`가 없어 다른 지역이 그 레지스터를 쓰지 않는다. 따로 다룰 것이 없었다.
- 예제 67개 중 64개의 main이 MIR로 간다. 남은 셋(`fiber` · `happy` · `next_prime`)은 제너레이터 호출.
- 명령 수(Debug, `-Dmir -Dno-inline`, 이 조각 전과 비교): fmt · collatz 0, port_scanner · word_count +1, 짧은 시험 스크립트 74 → 84.
  늘어난 것은 함수에서와 같은 호출 인자 · 결과의 `mov`(아래 "남은 것" 2)다.
- 기본 · `-Dmir` · `-Dmir -Dno-inline` 전체 시험 통과(1,604, lib의 `persist_main` 시험 포함), `task verify` 통과.
- `src/test` 전체에서 main이 트리 경로에 남는 것은 22건(Fable 리뷰 집계): 제너레이터 호출, `declare_local PartialVector`,
  `set_global`, `suspend_`.
- Fable 리뷰: MIR main 경로 · 공통 경로 모두 버그 없음(REPL 이월 지역을 중첩 블록 · 루프 뒤 선언, 여러 레지스터 구조체, 스택 성장
  중 `&x` 보유 등으로 시험).

열일곱 번째 조각(2026-12-17): 제너레이터

- 몸체: Body 종류 `generator`. 반환 칸(지역 0)은 `?T`로 둔다. `ret_gen` 때 VM이 생성기 포인터를 쓰고, `yield`마다 `set_ret`이
  `?T`를 쓴다(`?T`는 포인터보다 작지 않다, `emit.pushFuncBlockCommon`).
- 모델: `return_gen`에 재개 블록 `resume_`를 더했다(정상 후속 하나, deinit은 side code). 마지막 `yield`(`ret_y`의 끝 표시)는
  새 terminator `yield_end`, 이어지는 `yield`는 `suspend_`(kind `yield`, `resume_`, `deinit`). `suspend_`의 `end`는 없앴다.
- deinit 코드(`ret_gen` · `yield`마다, sema가 그 자리에 살아 있는 지역을 소멸하고 `yield_end`로 끝냄)는 따로 내린다
  (`lowerSideCode`). VM은 `ret_gen` · `ret_y` 바로 다음 명령을 deinit pc로, 오프셋 자리를 재개 pc로 읽는다. 그래서 deinit 블록을
  정상 후속의 첫째로 두어 배치가 명령 바로 뒤에 놓게 하고(트리 경로와 같음), 재개 오프셋은 재개 블록이 놓일 때 고친다(fixup
  `resume_gen` · `resume_y`, u16 넘으면 컴파일 오류). deinit 코드가 없으면 오프셋이 4(`ret_y`) · 5(`ret_gen`)라 VM이 deinit 없음으로
  읽는다. 처음에는 deinit 코드를 side code로 몸체 뒤에 두고 `jump`로 갔는데, 리뷰가 긴 직선형 제너레이터(9,000줄)에서 그 `jump`가
  32767칸을 넘어 컴파일 오류가 되는 회귀를 찾았다. `ret_gen`의 프레임 끝은 트리 경로처럼 `endFunc`가 프레임 크기로 고친다(`ret_gen_pc`).
- 호출: 제너레이터 함수 호출은 반환 칸을 `?T` 크기까지 잡는다. `gen_next` · `gen_end`는 callee `gen_next` · `gen_end`의 호출
  terminator(`genGenCall`): 반환 칸, 호출 정보 4칸, 포인터 배치, cancel site는 트리 경로와 같다.
- 예제 `fiber` · `happy` · `next_prime`의 제너레이터와 main이 MIR로 간다. 남은 것은 core의 `await_` · `fiber_resume`뿐.
- 명령 수(Debug, `-Dmir -Dno-inline`, 이 조각 전과 비교): happy +73(`main` 311 → 384), next_prime +66. 늘어난 것은 거의 `mov`(happy
  `main` 14 → 115)로, 호출 인자 · 결과의 `mov`(아래 "남은 것" 2)다.
- 시험 `concurrency/generator_values.cy`(여러 레지스터 `yield`, `yield`를 건너 사는 관리 지역, 멈춘 채 버린 생성기의 deinit 코드,
  함수 값으로 부른 제너레이터).
- Fable 리뷰: MIR만의 동작 버그 없음(중첩 루프 · `switch` 안 `yield`, 넓은 `?T`, 모든 멈춤 자리의 drop, 실행 중 · 멈춤 중 fiber
  cancel, 스택 성장, 인라인 켠 빌드). 반영: 위 deinit 배치 회귀. 두 경로 공통 N-94(함수 값으로 부른 제너레이터의 프레임이 호출자
  지역을 덮음)를 고침(`emit.callRetSlotType`). 값으로 끝난 제너레이터를 `for`로 돌리면 다음 `next`가 'The generator is already done.'으로
  panic하는 것은 언어 결정이라 남김.

열여덟 번째 조각(2026-12-17): `await` · `suspend` · `fiber_resume`

- `await`: terminator `suspend_`(kind `await_`, `value`는 future). VM은 멈춘 fiber를 `await` 명령 자체에서 다시 돌리고 그때 future
  레지스터를 다시 읽는다. future 임시의 storage는 문장 끝(재개 블록)까지 살아 그 사이 다른 값이 레지스터를 쓰지 않는다. 메모리에서
  읽어 scratch에 둔 future는 살아 있는 지역이 덮지 않아 포인터 배치에 따로 표시한다(`markSiteSlot`). 배치 · cancel site는 `await`
  명령의 pc(`bc_gen.gen_await`).
- `suspend`: terminator `suspend_`(kind `suspend_`). 재개는 다음 명령이라 배치 · cancel site는 `suspend` 다음 pc다.
- `fiber_resume`: callee `fiber_resume`의 호출 terminator. 재개한 fiber는 제 스택에서 돌아 이 프레임은 그 아래에 없으므로 포인터
  배치도 cancel site도 없다(pad 안이어도 `.keep`을 만들지 않는다). 결과는 목적지 레지스터에 바로 쓴다.
- 시험 `concurrency/fiber_stop_sites.cy`(중첩 루프 · `continue` · `break` 사이의 `suspend`, 루프 안 `await`, 지역을 가진 채
  `suspend`에서 취소된 fiber의 drop).
- 집계(`src/test` · 예제 1,698 파일, Debug `-Dmir -Dno-inline`의 `-v`): 트리 경로에 남는 함수는 여섯뿐이다. `large operand before
  a call`(`call_large_struct_frame.cy`의 둘, 2단계), 크기 0 전역의 `set_global`(`global_empty.cy`의 `main` · `@init`),
  `declare_local PartialVector`(`core/Slice.cy` · `core/PartialVector.cy`의 `main`). core의 `run` · `await`가 모두 MIR로 간다.
- Fable 리뷰: MIR만의 버그도 공통 버그도 없음(scope fiber가 부모 스택 borrow를 든 채 `suspend`에 서 있을 때의 스택 성장, 제너레이터 ·
  클로저 안 `suspend` · `await`, pad 안 resume, `@deinit` 안에서 멈춘 fiber의 cancel). 알아 둘 불변식: `suspend` 바로 다음 명령이
  제 pc를 cancel site로 쓰면(인자 없는 호출) `cancel_table`에 같은 pc가 둘 생기고 `thread.get_cancel_pad`는 아무것이나 고른다. 두
  pad가 늘 같아 지금은 문제가 없다(두 경로 공통).

열아홉 번째 조각(2026-12-17): `[..N]T`와 크기 0 전역의 대입

- 크기 0 전역의 `set_global`: 값만 평가한다(`lowerVoid`). 전역 주소는 읽지 않는다(트리 경로는 주소를 계산하고 0바이트를 쓴다).
- `[..N]T`(`partial_vector`)를 값 타입으로(`isValue`). `init`은 길이(`i64`, 0) 뒤 원소(8부터)를 `init` aggregate로 내고,
  `mir_bc.initFields`가 그 배치를 준다. 나머지는 `push_struct_init_to`가 0으로 채운다(트리 `gen_init_to`와 같은 `memsetz`).
- 같이 찾은 두 경로 공통 결함 N-95: `[..N]&T`의 원소가 스택 이동 때 고쳐지지 않았다(`mark_stack_ptr_bytes` · `may_hold_stack_ptr`에
  `partial_vector`가 없었음). 고침 `fd84fce1`, 시험 `types/partial_vector_stack_grow.cy`.
- 이로써 `src/test` · 예제에서 트리 경로에 남는 함수는 `large operand before a call`의 둘(`call_large_struct_frame.cy`)뿐이다.
- Fable 리뷰: 두 커밋 모두 버그 없음(소멸자 원소의 덮어쓰기 · 오류 전파, `[..N]&T`를 struct 필드 · option · 인자 · 반환 칸 ·
  fiber에 두고 스택 성장, `[..8000]int`, 크기 0 전역 모든 꼴). 시험 밖에서 트리 경로에 남는 꼴: 크기 0 전역 읽기('global E'),
  소멸자 있는 크기 0 전역 대입, `&[..N]T`의 `Ptr[T]` 변환('add'). 두 경로 공통 제약: 관리 원소 `[..N]T`의 복사(`q := pv`)는
  실행 시간 'Unsupported: [..3]str'(core `@copy`에 `partial_vector` 갈래 없음).

남은 것(덮는 범위를 넓힐 순서)

1. 큰 피연산자(`large operand before a call`, 2단계에서 인자 칸에 바로 평가).
2. 남은 `mov`: 피연산자 자리의 재해석(`as[Raw] x`)이 임시와 `mov`를 남긴다(`int.umul` · `Ptr[T].+`가 명령 2개 늘어남). 호출 인자는
   임시에 계산한 뒤 인자 칸으로, 호출 결과는 반환 칸에서 임시로 옮긴다. 인자 칸은 블록의 다른 임시 레지스터와 겹쳐 지금의
   배정으로는 미리 정할 수 없다. 2단계 복사 전파나 레지스터 합치기(coalescing)로 없앤다.
3. 컴파일 시간: 위 "측정"의 줄일 방법. 인라인을 끈 빌드끼리 트리 경로 대비 +5% 안이 목표.

### 2단계 (2026-12-17 시작, 진행 중)

첫 조각(2026-12-17): 인라인

- 자리: 계획은 "MIR 패스"였지만 lowering 중에 한다(`mir_lower.lowerInline`). 트리 경로처럼 callee의 트리 IR을 호출자의 Body에
  바로 내린다. MIR 대 MIR 패스로 하려면 callee마다 Body를 따로 내려 두고(캐시) 지역 · 블록 번호를 옮겨 붙여야 해서, 컴파일
  시간 예산(5절)이 빠듯한 지금은 같은 일을 두 번 하는 셈이다. 인라인 판단을 다른 최적화 뒤로 미룰 필요가 생기면 그때 옮긴다.
- 조건: 트리 경로와 같다(`bc_gen.can_inline` · `inline_cost_fits`, `project_bc_inline.md` 1 ~ 5단계). 핫 판정의 루프 깊이는
  `Lowerer.loop_depth`, 오류 경로는 `cold_depth`(`bc_gen.stmts_end_in_never`), pad 안은 인라인하지 않음(트리의 `cold_depth`).
  프레임 크기 한도(`inline_max_reg_end` 160)는 배정 전이라 알 수 없어, 반환 값 · 매개변수 · 살아 있는 지역 · 임시의 레지스터 합으로
  어림한다.
- 내리기: 인자는 호출처럼 평가하고(`lowerArgs`) 매개변수마다 새 지역에 대입한다(타입이 비트만 같으면 `bitcast`, `Ptr`를 `&T`로).
  callee의 트리 IR 지역 id는 `ir_base`부터, `break` · `continue`의 block offset은 `scope_base`부터 센다. `set_ret`은 반환 임시에,
  `ret`은 callee 지역의 `storage_dead` 뒤 이어지는 블록으로 가는 `goto`. 몸체 뒤 반환 임시를 목적지로 옮긴다. callee의
  `nop_label`은 다른 chunk의 IR 버퍼라 내지 않는다.
- cancel: callee 안 지점의 pad는 callee chunk에서 찾고, 그 pad의 `ret`은 인라인한 호출의 pad로 가는 `goto`다(트리
  `push_cancel_site`의 parts 사슬). 호출의 pad는 처음 필요할 때 호출 시점의 지역 대응으로 내린다(`callCancel`): 미리 내리면 아무
  지점도 가지 않는 블록이 남아 검증기가 거부한다. 섞임 규칙(모두 pad · 모두 keep, 아니면 항목 없음)은 종류만 먼저 따진다
  (`callCancelKind`).
- 디버그: 문장 · terminator마다 `inline_site`(`Body.inline_sites`, 부모 site 포함). `mir_bc`는 site마다 `funcs_debug` 항목을 만들고
  (`initSites`), 배치된 순서대로 내보내며 `ByteCodeBuffer.inline_sites`에 구간을 연다 · 닫는다(`enterSite`). 블록 배치 때문에 한
  site가 여러 구간이 될 수 있는데, 구간이 site처럼 중첩되고 시작 순서로 쌓이므로 `debug.getInlineSite`가 그대로 읽는다. 디버그
  심볼은 `Chunk.mir_inline`의 프레임으로(`pushFailableDebugSym`), 진단 위치는 가장 바깥 호출 노드로.
- 덮는 범위: 인라인을 켠 `-Dmir`에서 예제 셋 `fmt` · `port_scanner` · `collatz`의 모든 함수가 MIR로 간다(1단계까지는 인라인할
  호출이 있는 함수가 트리 경로에 남았다).
- 명령 수(Debug, 인라인 켬, 트리 경로 대비): fmt 28,261 → 29,986(+6.1%), port_scanner 31,963 → 36,140(+13.1%), collatz 8,028 → 8,699
  (+8.4%). 늘어난 것은 매개변수 바인딩과 반환 임시의 `mov` 사슬, 트리의 `&local` 인자 바인딩(`addr_of_local_arg`: 매개변수를 지역
  자체로 묶어 `p.*.f`를 레지스터 필드로 읽음)이 없는 것. 다음 조각인 복사 전파가 없앨 몫이다.
- 시험 `functions/inline_cancel.cy`(인라인한 몸체 안에서 멈춘 fiber를 취소: callee 지역, 호출자 지역 순서로 정리, 루프 안 인라인).
- 세 빌드 전체 시험(1,609) · `task verify` 통과.
- Fable 리뷰: 이 조각의 버그 없음(3단 중첩 · 루프 · 뒤로 밀린 cold 블록의 트레이스, 중첩 인라인 안 cancel과 keep 사슬, 재귀 한 단계,
  `x = f(x)` · `p = f(&p)`, 제너레이터 · 람다 · main, 큰 struct 인라인 3,000회). 반영: 인자 수와 매개변수 수가 다르면 내리지 않음.
  트리 경로만의 기존 결함 N-96(인라인된 몸체의 pad 안 panic 트레이스가 뭉개짐)을 등록. MIR은 pad 문장에도 site를 달아 옳게 펼친다.
- 측정(ReleaseSafe, 인라인 켬, `bench_baseline.sh`, 트리 경로 → MIR): 본문 시간 fib 20.2 → 23.5 ms(+17%), for 27.0 → 38.4(+42%),
  string/index 53.5 → 53.5, heap 19.7 → 25.1(+28%), alloc 530 → 597(+13%), fiber 19.3 → 23.5(+21%). `cyber compile` fmt 22.3 → 27.6 ms
  (+24%), port_scanner 23.3 → 30.7(+32%), `print(1)` 7.1 → 7.6. 인라인으로 핫 함수가 MIR로 오면서 `mov` 사슬이 핫 루프에 들어갔다.
  1단계 완료 기준(벤치 ±3%)과 2단계 완료 기준을 맞추려면 복사 전파 · 레지스터 합치기가 먼저다. 컴파일 시간은 인라인한 몸체마다
  내리기 · 배정을 다시 하는 비용이 더해졌다.

둘째 조각(2026-12-17): 레지스터 합치기(`src/mir_coalesce.zig`)

- 복사 전파를 MIR을 고쳐 쓰는 패스로 하지 않고 레지스터 배정에서 한다. `d = s`(`use`, 같은 크기 타입 사이 `bitcast`)의 두 지역이
  서로 다른 값을 쥐는 때가 없으면 같은 레지스터를 주고, `push_mov`가 제자리 이동을 건너뛰어 `mov`가 사라진다. MIR을 고치면 `s`의
  저장소 수명(`storage_dead`)을 늘려야 하는데, 배정에서 하면 수명 표시를 그대로 둔다.
- 간섭: 역방향 값 활성 분석(저장소가 아니라 값이 다시 읽히는가), Chaitin 꼴. 쓰기는 그 뒤 살아 있는 지역과 간섭하되 복사의 원본은
  빼고, 복사가 아닌 쓰기는 자기 피연산자와도 간섭한다(한 문장을 여러 명령으로 내며 목적지를 먼저 쓰는 경우). 주소가 잡힌 지역은
  빼고, 호출 목적지는 `next` 간선에서만 쓰기로 본다(pad는 옛 값을 본다). `trunc`는 복사가 아니다: 명령이 좁은 피연산자를 제
  레지스터에서 확장한다(`genCompare`, `widthBin`).
- 묶음: 복사를 프로그램 순서로 보며 union-find로 합친다. 묶음은 멤버 저장소 범위의 hull을 한 구간으로 받고, 선형 스캔은 가장 먼저
  시작하는 멤버(lead)에게 레지스터를 준다. 파라미터가 든 묶음은 파라미터 레지스터를 쓴다. 파라미터 포인터 배치는 `beginFunc`가 한 번
  표시하므로, 스택 포인터를 담을 수 있는지가 파라미터와 같은 멤버만 받는다.

셋째 조각(2026-12-17): 호출 칸 배치

- 트리 경로는 인자를 인자 칸에 바로 계산하고 결과를 반환 칸에 둔 채 쓴다. MIR은 임시에 계산해 칸으로 옮기고 결과를 옮겨 왔다.
- `Gen.wantFrameSlots`가 호출마다 칸을 받을 lead를 고른다: 목적지(그 묶음이 cancel pad에서 옛 값으로 읽히지 않고 주소가 잡히지
  않음), 호출 뒤 값이 필요 없는 인자. 선형 스캔이 그 lead를 처음 만날 때 호출 시점까지 사는 구간 위로 프레임 시작을 정하고, 칸이
  비어 있으면 거기 둔다. 생성 때 `frameStart`가 다시 검사한다: 저장소가 살아 있는 지역이 모두 그 호출의 칸에 제자리로 있거나
  프레임 아래에 있으면 그 자리를 프레임으로 쓰고, 아니면 예전처럼 옮긴다. `genCall`은 칸을 모두 잡은 뒤 값을 옮긴다.
- 리뷰가 찾은 회귀: 주소가 잡힌 목적지를 반환 칸에 두면 callee가 결과를 쓴 뒤 도는 소멸자가 포인터로 그 지역을 고친다(`s = f(&s)`).
  목적지 묶음의 모든 멤버가 분석 대상일 때만 둔다. 트리 경로는 일부러 그렇게 한다(N-98, 시험 `functions/call_dest_address.cy`는 MIR
  빌드만). 같이 찾은 두 경로 공통 결함 N-97(`^Generator`를 돌려주는 일반 함수의 반환 칸 크기)을 고쳤다.

넷째 조각(2026-12-17): 주소 전달(`src/mir_opt.zig` `forwardAddrs`)

- 모든 쓰기가 한 지역 `x`의 주소인 지역 `p`(복사 · `bitcast` 사슬 포함, 자신은 주소가 잡히지 않음)의 `p.*.rest`를 `x.rest`로 바꾼다.
  인라인한 메서드의 `self = &&arr`가 `arr`의 레지스터 필드를 바로 읽는다(트리의 `addr_of_local_arg`). 더 읽히지 않는 `p`의 쓰기는
  `undef`(코드 없음)로 바꾸고 사슬을 따라 되풀이한다.
- 리뷰 반영: `x`의 저장소가 모든 경로에서 살아 있는 지점에서만 바꾼다(앞방향 must 분석, `mir.verify`와 같은 꼴). 안전하지 않은
  코드(인라인된 함수가 지역의 `Ptr`를 돌려줌)에서 `x`가 끝난 뒤 `x`를 쓰게 되어 trace 빌드의 검증이 panic했다.
- 리뷰(조각마다 Fable, 트리 경로 대비 차등 퍼징 포함): 합치기는 재현되는 버그 없이 잠재 위험 셋(`trunc` 복사, pad 간선의 목적지
  kill, 파라미터 묶음의 비포인터 멤버)을 막았다. 칸 배치는 위 회귀, 주소 전달은 위 저장소 범위를 반영했다.

컴파일 시간(2026-12-17)

- 세 패스를 더한 뒤 `cyber compile`이 1단계 대비 fmt +22%, port_scanner +30%였다. 함수별 계측과 xctrace(Time Profiler)로 본 원인은
  큰 함수(인라인한 몸체가 든 `indent` · `@destruct`)의 문장 수에 비례하는 순회였고, 고정점 반복 수는 작았다(함수당 1 ~ 3).
- 합치기: 복사 쌍 · 주소 잡힌 지역은 가벼운 `scan`으로 먼저 찾고, 대상 지역이 있을 때만 그 지역을 건드리는 문장만 사건으로 남긴다.
  블록마다 gen · kill, 후속 블록 목록을 미리 만들고, `Stmt` · `Terminator`를 값이 아니라 포인터로 받는다(큰 union 복사가 가장
  뜨거웠다). fmt에서 2.65 → 2.05 ms.
- 주소 전달: 주소 수집 · 읽기 수 · 후보 자리(`p.*...`)를 한 번의 순회로 모으고, 복사만 고정점으로 다시 본다. 저장소 must 분석은
  gen · kill로, 바꾸기는 후보가 있는 블록만 걷는다. 내리기가 지역 전체의 주소를 만들 때 세우는 `Body.local_addrs`가 없으면 바로
  돌아간다(fmt 함수 732개 중 207개만 들어감).
- 결과(ReleaseSafe, hyperfine `-N -w 5 -r 60`): fmt 29.2(1단계) → 32.2 ms(+10%), port_scanner 33.3 → 37.3 ms(+12%). 트리 경로는
  24.5 · 26.5 ms. 정규화 바이트코드는 예제 67개 모두 같다. 남은 몫은 합치기 약 2 ms와 주소 전달 약 1 ms다. 2단계 예산(단계 전 대비
  5%)을 아직 넘는다. 1단계 자체도 트리 대비 +20%라 예산 밖이었다(위 인라인 조각의 측정). 다음 후보는 내리기에서 복사 쌍과 주소
  정의를 기록해 첫 순회를 없애는 것, 저장소 고정점(`assignRegs`)과 값 활성 분석을 한 순회에 하는 것이다.
- 본문 시간(ReleaseSafe, `bench_baseline.sh`, 트리 → 1단계 → 지금): fib 20.1 → 23.6 → 19.6 ms, for 27.1 → 38.6 → 24.6, string/index
  53.5 → 53.6 → 53.5, heap 19.7 → 25.1 → 17.7, alloc 531 → 597 → 535, fiber 19.3 → 23.4 → 19.8. 모두 1단계보다 낫고 트리 대비 ±3% 안
  이거나 빠르다(for −9%, heap −10%). 같은 실행의 `cyber compile` port_scanner 23.5 → 30.8 → 35.0, fmt 22.2 → 27.4 → 29.9, `print(1)`
  7.0 → 7.7 → 7.7, `use os` 9.1 → 9.7 → 10.2.
- Fable 리뷰: 부모 커밋과 다르게 결정하는 경우 없음(코퍼스 `.cy` 1,725개의 ReleaseSafe · Debug 덤프, 퍼저 넷 12,000 시드의 덤프와
  실행 출력). 세 빌드 전체 시험 통과.

컴파일 시간 둘째(2026-12-18, `7ac3b4e5`)

- 계측: 함수별 타이머와 단계별 누적(임시, 커밋 안 함). fmt 한 번(731 함수, MIR 문장 39.8k개, 그중 storage 표시 26k개)에 내리기
  2.5 ms, 주소 전달 1.2, 저장소 고정점 1.0, 합치기 2.0(첫 순회 0.25, 사건 해독 0.62, gen/kill 0.21, 값 활성 0.38, 간섭 0.25, 합침
  0.11), 선형 스캔 · 칸 배치 0.7, 방출 3.3 ms. 트리 경로의 `genAll` 전체는 3.4 ms.
- 저장소 범위: 블록마다 살아 있는 지역 전부의 범위를 늘리던 것을, 범위 끝을 살아 있는 동안 미뤄 두고 블록 경계에서 들고 나는
  지역(앞 블록 끝 집합과 이 블록 시작 집합의 워드 차)만 처리한다. side 코드는 예전 방식. 1.0 → 0.7 ms.
- 합치기: 첫 순회를 `assignRegs`의 저장소 순회 첫 바퀴에 얹었다(`mir_coalesce.Scan`). gen/kill은 사건 해독과 한 순회에, storage ·
  nop 문장은 해독 전에 건너뛴다. 간섭은 대칭 행렬 대신 쓰기 지역의 방향 행(`writes`)과 묶음 멤버 집합(`members`): 쓰기마다 비트 하나씩
  세우던 것이 워드 합집합 하나가 된다. 값 활성 고정점은 마지막 방문 뒤 후속의 live-in이 바뀐 블록만 다시 본다.
- 주소 전달: 장소마다 다시 switch하던 `PlaceIter`를 직접 방문(`stmtPlaces` · `termPlaces`)으로, must 분석을 원시 워드와 작업
  목록으로. 1.2 → 0.77 ms.
- 호출 지점 포인터 배치(`setSiteLayout`)는 살아 있는 지역과 `sp_set`의 워드 교집합만 돈다.
- 해 보고 버린 것: storage 표시를 첫 순회에서 목록으로 모아 must 분석의 gen/kill이 문장을 다시 돌지 않게 하기(측정 차이 없음).
- 결과(ReleaseSafe, hyperfine `-N -r 80`, 같은 실행, 트리 → 1단계 → 이전 → 지금): fmt 22.2 → 27.3 → 30.1 → 28.6 ms(1단계 대비
  +4.8%, 예산 안), port_scanner 23.3 → 30.7 → 35.0 → 33.4 ms(+8.8%, 예산 밖). 정규화 바이트코드는 `.cy` 1,704개 모두 이전과 같다.
- 세 빌드(기본 · `-Dmir` · `-Dmir -Dno-inline`) 전체 시험 통과. Fable 리뷰: 다섯 변경 모두 이전과 같은 결과(코드 대조와 무작위 생성
  프로그램 1,500개의 덤프 비교, 차이 0). 참고로 `coalesce`는 같은 body의 `Scan`이 먼저 돌았다는 전제에 기댄다(호출처는 `assignRegs` 하나).
- port_scanner에서 1단계 대비 남은 몫은 합치기 약 1.7 ms와 주소 전달 약 1.1 ms(400회 프로파일). 다음 후보: 내리기가 복사 쌍 ·
  주소 정의를 기록해 두기(주소 전달이 `undef`로 바꾼 정의는 빼야 함), 문장 수 자체(storage 표시가 65%)를 줄이는 표현, ReleaseSafe의
  해제 메모리 채우기(`DebugSym` 표 · 블록 문장 목록 증가, 트리와 공통 약 0.3 ms).

컴파일 시간 셋째(2026-12-18)

- 프로파일(port_scanner 400회, `record.sh`): 1단계보다 늘어난 몫이 합치기 약 700 샘플, 주소 전달 476, `wantFrameSlots` 95,
  `assignRegs` 자체 +130이었다. 함수 501개에 고르게 퍼져 한 곳을 고치는 걸로는 줄지 않는다. `Stmt`는 136바이트이고 문장의 65%가
  storage 표시라, 패스마다 표시를 건너뛰려고 큰 문장을 훑는 비용이 컸다.
- storage 표시를 문장에서 뺐다: `Block.marks`(`Mark{at, local, live}`, 12바이트), `at`은 표시가 앞에 오는 문장 번호(`stmts.len`이면
  terminator 앞). 문장은 append만 되므로 `at`이 어긋나지 않는다. 출력기는 예전처럼 문장 사이에 찍는다. 검증기는 순서가 틀리거나
  terminator를 넘는 표시를 `bad_mark`로 알린다. `assignRegs`의 위치는 k번째 표시를 `pos + at + k + 1`에 두어 예전과 같다. 방출에서
  표시는 `enterSite`를 거치지 않는다(코드를 내지 않으므로 빈 site 조각만 줄어든다).
- 후속 목록 표: `Body.buildSuccs`가 블록마다 후속을 `successors()` 순서(호출의 `next` 먼저)로 한 번 만들고, 주소 전달 · 합치기 ·
  저장소 범위가 함께 쓴다. terminator 없는 블록은 후속 없음으로 두어 검증기가 `no_terminator`를 알리게 한다.
- 선형 스캔: pinned 범위를 넣을 때 매번 정렬 삽입하던 것을 append 뒤 한 번 정렬로, 끝난 범위 제거를 한 번의 압축으로. `setCopy`는
  두 타입이 같으면 크기 비교를 건너뛴다. 이 둘과 후속 표는 측정 차이가 거의 없었고, 표시 분리가 약 0.8 ms를 줄였다.
- 해 보고 버린 것: `Scan`과 합치기의 문장 해독을 한 번으로(예상 이득 0.1 ~ 0.15 ms, 복잡도에 비해 작음).
- 결과(ReleaseSafe, hyperfine `-N -w 10 -r 200`, 같은 실행, 트리 → 1단계 → 이전 → 지금): port_scanner 23.3 → 30.6 → 33.1 → 32.0 ms
  (1단계 대비 +4.8%, 예산 안), fmt 22.0 → 27.1 → 28.6 → 27.8(+2.5%), `print(1)` 7.3 → 7.8 → 7.8 → 7.7, `use os` 9.4 → 9.9 → 10.2 →
  10.1. 명령어 수는 port +1.4%, fmt +1.6%. 남은 몫은 합치기 자체와 주소 전달이다.
- 정규화 바이트코드는 `.cy` 1,704개 모두 이전과 같다. 세 빌드 전체 시험과 lib 시험(기본 · `-Dmir`) 통과. Fable 리뷰: 세 빌드에서
  디버그 표(`inline_sites` · 포인터 · 취소 표)까지 레지스터 번호 수준으로 같음(1,704개, 차이 0). 리뷰가 찾은 lib 시험의 종결된
  블록에 표시 넣기(assert)를 고쳤고, `buildSuccs`가 검증기보다 먼저 panic하던 것도 고쳤다.

남은 복사 줄이기(2026-12-18)

- 먼저 바로잡은 것: HANDOFF의 "fiber +2%" 진단에 쓴 `zig-out-mir`가 합치기 전(12-17 오후) 빌드였다. 새로 빌드하면 MIR 경로의 명령 수가
  트리보다 적고(ReleaseSafe fmt 27,423 → 25,895, port_scanner 30,579 → 29,240), 점프가 점프로 가는 사슬도 fmt 45개뿐이다(트리 530개).
  그래서 4번(`goto`만 있는 블록 이어 붙이기)은 얻을 것이 작아 미뤘다. 핫 경로 함수를 트리와 나란히 비교해 남은 `mov` 꼴 셋을 고쳤다.
- 파라미터 묶음의 포인터 배치: `Generator.next`의 `_2 = bitcast copy _1 to Ptr`(`_1: &Generator`)가 합쳐지지 않아 `gen_next` 앞에
  `mov`가 남았다. 파라미터 묶음은 멤버의 타입이 파라미터와 같아야 했는데, `mark_stack_ptr_regs`는 단일 포인터(`&T` · `Ptr[T]` ·
  ex borrow)를 타입과 관계없이 같은 칸 표시로 남긴다. 같은 배치면 합친다(`mir_coalesce.sameLayout`).
- 인라인 인자: 인자를 모두 임시에 계산한 뒤 매개변수로 옮기던 것을, 매개변수 지역을 먼저 열고 인자마다 그 지역에 바로 계산한다
  (트리가 인자를 매개변수 칸에 바로 계산하는 것과 같은 꼴). 매개변수의 주소가 잡히면(`str`의 `copy_str` · `dtor_str`) 합치기가 손을
  못 대 `const_str` 뒤 `mov_3`가 남던 것이 사라진다. 왼쪽부터 하나씩 읽어 담으므로 `lowerArgs`의 순서 규칙(뒤 인자가 바꿀 수 있는
  지역은 먼저 읽기)이 그대로 지켜지고, 인라인 호출에서는 '큰 피연산자' 거부도 없어진다. 타입만 다른 같은 크기 값(`lowerInto`의
  `bitcast`)은 임시 대신 `lowerOperand`로 읽는다. 시험 `functions/inline_arg_order.cy`.
- 필드 하나 struct: `w = init W {move x}`(필드가 struct 전체)를 합치기에서 복사로 본다(`wrapOf`). `BorrowMark_`처럼 값을 감싸는
  struct의 `call → init → move` 사슬이 `mov` 하나가 된다. `genInit`은 이미 제자리에 있는 필드를 임시로 옮기지 않는다.
- 남은 것: `@borrow_mark`처럼 인라인된 몸체 안 호출의 인자 칸 배치. 선형 스캔이 원하는 lead를 처음 만날 때 그때 활성인 구간으로
  프레임 시작을 정해, 뒤에 시작해 호출 뒤까지 사는 지역(주소 잡힌 `str` 매개변수)이 끼면 칸을 못 쓰고 옮긴다(`copy_str` 뒤
  `mov_3`). 트리도 이 자리에서 스칼라 인자 넷을 옮긴다.
- 결과(ReleaseSafe): 명령 수 fmt 25,895 → 25,690, port_scanner 29,240 → 28,924, collatz 7,402 → 7,300. 본문 시간(`bench_baseline.sh`
  두 번, 트리 → 이전 → 지금) fib 20.7 → 20.1 → 19.6 ms, for 27.1 → 24.7 → 24.9, heap 19.8 → 17.8 → 17.5, alloc 540 → 540 → 527,
  fiber 19.4 → 19.8 → 19.5. `cyber compile`(hyperfine `-N -w 10 -r 150`, 1단계 → 이전 → 지금) port_scanner 31.2 → 32.9 → 33.0 ms, fmt
  27.6 → 29.4 → 28.4(잡음 범위, 이전과 차이 없음).
- 세 빌드 전체 시험 통과. Fable 리뷰: 재현되는 버그 없음(`.cy` 1,703개의 트리 대비 실행 비교, Debug 검증기, 바뀐 함수 4,364개 중
  늘어난 48개 확인). 단일 포인터 배치 주장(32비트 `ptr_hi` 포함)과 스택 이동 패치를 확인했다. 리뷰의 차등 시험 둘을
  `memory/coalesce_ptr_stack_move.cy` · `functions/inline_ptr_args_stack_move.cy`로 옮겼다. 위험으로 남긴 것: 인자 안 중첩 인라인의
  `regEstimate`가 바깥 호출의 이미 평가한 매개변수를 세지 않음(어림이라 정확성과 무관), 서로 다른 zero-size 타입의 인자는 이제 트리로
  물러남.

기본 전환(2026-12-18)

- 측정(ReleaseSafe, hyperfine, 같은 실행, 트리 → MIR): `use os` + `print(1)` 9.1 → 9.9 ms(+9.4%), `print(1)` 7.0 → 7.6(+8.6%),
  `cyber compile` port_scanner 23.3 → 31.8(+37%), fmt 22.1 → 28.0(+26%). 프로파일(startup 1,500회, port_scanner 400회)에서 코드 생성이
  startup 0.38 → 1.13 ms, port_scanner 4.4 → 13 ms. startup에서 더 든 몫은 내리기 0.28, 배정 0.39(합치기 0.15 포함), 방출 0.21, 주소
  전달 0.05, `beginFunc` 0.06 ms로 한 곳에 몰리지 않는다. 함수 204개 모두 MIR로 가므로(`-v`에 트리로 남는 함수 없음) 이중 작업은 없다.
- 해 보고 버린 것: 내리기 뒤 블록 정리(빈 `goto` 블록 건너뛰기, `goto` 하나로만 닿는 블록 붙이기, 번호 압축). 블록의 약 25%가
  문장 없이 `goto`로 끝나(startup 1,421개 중 346개) 블록 수를 30% 줄였지만 시간은 ±1%였다. 패스들의 비용은 블록 수보다 지역 ·
  문장 수를 따른다.
- 사용자 결정으로 예산을 startup +10% 이하로 조정하고(5절) `-Dmir`를 기본으로 켰다. 트리 경로는 `-Dmir=false`로 남긴다.
- 함수 단위 대체: 네이티브(64비트)에서는 `.cy` 코퍼스 전체(`src/test` · `examples`)에서 두 함수만 트리로 남는다
  (`functions/call_large_struct_frame.cy`, 'large operand before a call'). wasm32에서는 함수의 약 75%가 남는다(fmt 894개 중 675개,
  startup 344개 중 154개): 포인터 · 빌림이 4바이트라 `parameter type Ptr` · `Borrow` · `ExBorrow`, `argument type`, `return type`으로
  물러난다. 그래서 트리 경로는 MIR이 32비트 값을 덮기 전에는 지울 수 없다(4절 1단계의 "한 릴리스 뒤"를 이것으로 미룬다).
  `functions/call_dest_address.cy`는 64비트에서만 돈다(wasm에서는 `main`이 트리로 가 N-98 동작).
- 시험: `task verify` 16단계 통과(wasm behavior는 위 시험을 64비트로 묶은 뒤 다시 돌려 1,509개 통과). 남은 2단계 항목: SROA라 부른 레지스터 필드 · 오프셋 접기는 이미 MIR 경로에 있다(`mir_bc.locate`,
  `mir_lower`의 `p.*.f` 접기, `mir_opt.forwardAddrs`). bc_gen 쪽 같은 최적화는 트리 경로를 지울 때 함께 사라진다.

wasm32 덮기(2026-12-18)

- 원인: `mir_lower.isScalar` · `isValue` · `isZeroUnion` 등이 포인터 · 빌림 · 함수 포인터를 `size() == 8`일 때만 받아, wasm32에서
  함수의 약 75%가 트리로 물러났다(fmt 894개 중 675개). 판정을 `isWord`(8 또는 `bc_emit.ptr_bytes`)로 바꿨다. 방출은 이미 타입
  크기를 따랐다(`const_32`, `push_load` · `push_store`의 크기, `PtrSlot.ptr_hi`를 아는 `mark_stack_ptr_bytes`).
- 더 고친 것: `mir_bc.locate`의 `deref`가 레지스터 위 절반(오프셋 4)의 포인터 필드를 지역 주소로 읽음(`Mix{n i32, p Ptr}`의
  `m.p.*`, 전에는 `error.Unexpected`). 포인터 → 정수 `zext`(`@unsafeCast(int, self)`, `as[int] p`)를 받음(`widenBits`).
- 드러난 결함 N-99: `child != none`(`Ptr[void]`)의 비교가 64비트 `cmp`였다. 호스트 함수(`@scope_first`)는 4바이트만 써서(그 밖에
  `const_32`도 32비트만 씀), 위 절반의 쓰레기 때문에 null이 null이 아니었다(`memory/move_scope.cy`가 MIR에서만 실패: 트리로
  만든 `Scope.cancel_all`의 프레임이 MIR 호출자에서 다른 자리에 놓임). `pushCmp`의 포인터 · 함수 포인터 · enum 갈래가 8바이트
  미만이면 양쪽을 `zext`하고, `bc_emit.push_is_zero`가 8바이트 미만 값을 넓혀 검사하고, VM `UnwrapNZ` · `ReleaseOpt`가
  `uintptr_t`로 본다. `@unsafeCast(int, p)`는 빌림뿐 아니라 `Ptr[T]` · `^T`도 `zext`한다(전에는 4 → 8 `bitcast`라 위 절반이 따라옴).
- Fable 리뷰: 새 결함 없음. 위 절반에 `0xDEADBEEF`를 넣는 오염 VM(`LOAD_32` · `CONST_32` · 좁은 호스트 반환)으로 MIR · 트리
  behavior가 모두 통과해 다른 소비자가 없음을 확인했다. 놓친 `ReleaseOpt`(임베더가 `?^T`를 4바이트로 돌려줄 때만 닿음)와
  `@unsafeCast`의 좁은 조건, 원인 서술의 오류(`const_16`)를 반영했다.
- 결과: wasm에서 `src/test` · `examples` 전체의 대체 함수 2개(네이티브와 같은 `call_large_struct_frame.cy`). 네이티브 바이트코드는
  예제 67개 정규화 덤프가 HEAD와 같다. 시험: 네이티브 `task test`, wasm MIR · `-Dmir=false` 모두 behavior · cli · lib · trace 통과.
  `functions/call_dest_address.cy`를 wasm에서도 돌린다.
- 찾는 법(다음에 또 쓸 것): 함수 하나만 MIR로 바꿔 깨지는 함수를 이분 탐색했다(`genFuncBlock`에 임시 카운터), 그다음 Debug wasm의
  `vm.c` `TRACE_DUMP_OPS`와 레지스터 값 출력으로 실행을 따라갔다.

1단계 마감 M1 ~ M3(2026-12-18)

- M1 `ffc30e99`: 코드 생성 드라이버를 `src/codegen.zig`로(함수마다 `mir_bc` 먼저, 못 하면 `bc_gen`), 인라인 정책을
  `src/inline_policy.zig`로(`can_inline` · 비용 세기 · 한도 상수 · `stmts_end_in_never`). MIR 파일은 `bc_gen.zig`를 import하지 않는다.
  트리 전용으로 남긴 것: `InlineCtx`, `CancelSite`(`chunk.zig`가 들고 있음), `inline_cost_fits` · `keep_chain`(MIR은
  `mir_lower.inlineCost` · 자기 `keep` 판정).
- M2 `75ee2136`: 트리의 레지스터 할당 층(`Cstr` · `selectReg` · `pop_temp_value` · `pop_regs` · `reserve_reg` · `beginCall` ·
  `endCall` · `Block` · `popLoopBlock` · `mainEnd` 등 18개, 약 330줄)을 `bc_emit.zig`에서 `bc_gen.zig` 끝으로 옮겼다. 고른 방법:
  `bc_emit` 선언마다 사용처를 세고, 다른 파일이 쓰거나 공용 선언이 쓰는 것은 공용으로 닫아(closure) 나머지만 옮김.
  `bc_emit.zig` 1,818 → 1,491줄. `GenValue`는 공용 함수(`genConstInt` 등)의 서명에 있어 남겼다.
- M3 `6bb25865`: MIR 주석이 트리 함수를 명세로 가리키던 약 130곳을 규칙 자체로 바꾸거나(대부분 이미 규칙을 적은 문장의 출처
  괄호라 지움) 결정 문서(`project_eval_order.md` 등)를 가리키게 했다. 남은 `bc_gen` 언급은 "덮지 못한 함수는 트리로" 뿐이다.
- 확인: 세 커밋 모두 예제 67개 정규화 바이트코드가 같다. Debug · ReleaseSafe · `-Dmir=false` 빌드. `task verify` 17단계 통과.
- Fable 리뷰: 동작 변화 없음(`-Dmir=false` · `-Dno-inline` 덤프 134쌍도 같음). 반영: `Block`은 `emit.pushBlock` · `popBlock`과
  `get_uniq_ptr_layout`이 쓰는 공용 타입이라 `bc_emit.zig`로 되돌림(사용처 계산이 `c.blocks`를 거치는 쓰임을 못 봄), 인라인 자리
  규칙은 `inline_policy`가 아니라 `mir_lower.inlineCost`라고 주석을 바로잡음, `CALL_ARG_START`(`vm.h`) 근거, 'main block' 로그를
  `codegen`으로. M5 때 지울 것으로 적어 둔 것: `chunk.zig`의 `cancel_sites` · `inline_ctx`, `emit.local_slot`의 `inline_local_base` ·
  `.addr_of`, `InlineCount.pinned` · `bc_param_pinned`, 트리를 가리키는 남은 주석(`ir.zig` · `chunk.zig` · 시험 주석 · `build.zig`).

1단계 마감 M4 첫 시도(2026-12-18, `ad5ec727`, `f313cf3d`로 되돌림)

- 'large operand before a call'(뒤 피연산자가 코드를 돌리는 호출 앞의 64레지스터 넘는 자리를 임시로 복사) 대체를 지웠다. 시험
  `functions/call_large_struct_frame.cy`의 `go2` · `wrap_one`은 프레임이 트리와 같았고, 코퍼스 대체가 64비트 · wasm32 모두 0이 됐다.
- Fable 리뷰가 회귀를 찾았다: `go2`는 임시가 파라미터와 합쳐져 칸 배치를 타지 않았을 뿐이다. 임시가 실제로 생기면 프레임이
  커지고(`Big` 3001레지스터로 `f2(b, c, b, one())` 24,025 대 트리 15,020), 한도 근처에서는 트리가 컴파일하는 프로그램을 'too
  large'로 거부한다(`f4(b, b, b, b, one())`, 중첩 `init`). 실행 결과가 틀린 경우는 없었다. 원인 다섯:
  1. 호출 결과인 피연산자(`_6 = call one()`)가 `one`의 반환 칸 want를 먼저 받아 바깥 호출의 인자 want를 못 받고, `frameStart`는
     그 지역 때문에 프레임을 위로 올린다. 복사를 부르는 뒤 피연산자가 보통 호출이라 거의 늘 걸린다.
  2. 큰 값을 돌려주는 중첩 호출(`f2(b, idb(c), d, one())`)도 같은 이유로 바깥 인자 칸에 놓이지 않는다.
  3. 이미 옮겨 준(move) 임시가 `storage_dead`가 호출 뒤에 있어 저장소 기준으로 살아 `frameStart`를 막는다.
  4. 중첩 `init`의 안쪽 값이 바깥 필드 자리에 만들어지지 않는다.
  5. managed 필드가 있는 큰 구조체는 sema의 `_seq := @copy(a)`에 `lowerArgs`가 복사를 또 더한다.
- 리뷰의 시제품(`Want.dest`: 인자 want가 앞선 반환 칸 want를 덮고, `frameStart`가 목적지에서 시작)은 1 · 2를 트리와 같게 만든다.
  M4는 1 ~ 5를 고친 뒤 대체를 지우고, 같은 자리 두 번 · 호출 뒤 사용 · 중첩 `init`을 한도 근처 크기로 시험에 더한다.
- 같이 한 M4b 조사(`mir_lower`의 `error.MirUnsupported` 111곳, `mir_bc`에는 없음): 사용자 프로그램이 닿는 계열 다섯.
  B1 `never` 식(`p.x = panic()`, `P{y=panic()}`, `^panic()`, `for 0..panic()`, `if panic():`, `never` 파라미터, `yield panic()`),
  B2 크기 0 값(크기 0 전역 읽기, `^e`, 캡처), B3 크기 0 `cunion`, B4 `switch` fallthrough(마지막 case가 fallthrough, fallthrough
  뒤 `else`: 대체한 트리가 컴파일러 panic 'access of union field 'jumpToEndPc' while field 'pc' is active'), B5 `cunion` ·
  부분 벡터 `==`(트리도 거부). 나머지는 sema가 막거나 반례가 없다. 재현 파일은 리뷰 작업 폴더(`review_m4/t2`)에 있었다.

1단계 마감 M4 둘째 시도(2026-12-18)

- `2f05d0ad`: 리뷰가 찾은 원인 다섯을 고치고 대체를 지웠다. 호출 결과인 인자는 뒤 호출의 칸을 받고 앞 호출의 프레임이 거기서 시작한다
  (`Want.dest`). `frameStart`는 호출 뒤 값이 필요 없고 호출이 읽지 않는 지역을 프레임이 덮게 둔다(`deadAtCall`). 호출로 옮겨 준 임시는
  호출 바로 뒤에 끝난다(`endMovedTemps`). 64레지스터 넘는 구조체 리터럴은 새 지역의 필드에 바로 만든다(`lowerFieldsInto`).
  `_seq` 지역은 다시 복사하지 않는다(`DeclareLocal.seq`).
- 재리뷰(Fable): 사용자 지역의 칸 배치 회귀(늦게 시작해 호출을 가로지르는 지역이 프레임 안에 놓임), 리터럴 패딩이 0이 아님, 루프 안
  리터럴. `5aac719c`와 뒤 커밋: 늦은 지역이 있으면 그보다 먼저 시작한 lead만 칸을 포기하고 `Want.dest`는 앞 호출의 반환 칸으로 돌아감,
  리터럴은 패딩 없는 타입만 필드별로 만들고 먼저 `undef`를 씀, 인라인 한도에 파라미터 크기를 셈, 생성 중 한도를 넘으면 트리로(M4c).
- 결과: 리뷰의 재현 약 90개가 출력이 트리와 같고 프레임이 트리 이하다(7개 함수는 트리로 대체). 예제 정규화 바이트코드는 기준선 대비
  -7,379 명령, 늘어난 파일 없음. 시험 `functions/call_large_operand_frame.cy`.

1단계 마감 M4c · M4b(2026-12-19)

- M4c `58d8e79c`와 뒤 커밋: 프레임 한도 대체를 알려진 꼴에서 0으로. 세 가지.
  1. coalesce 분석(`mir_coalesce.Input.across_calls`)이 저장소가 호출을 가로지르는 지역도 덮는다. 값만 읽고 끝난 포인터 임시(`&global`,
     `o.?`의 `unwrap_addr`)의 `storage_dead`가 호출 뒤라 `frameStart`가 덮지 못하던 것이 풀렸다.
  2. 인자 lead가 호출의 프레임 바닥을 정한 뒤 시작하는 지역은 아직 놓이지 않은 인자의 칸을 피한다(`PendingSlot`). 목적지 lead가
     정한 프레임은 예약하지 않는다(오래 사는 변수라 일찍 정해져 사이의 큰 지역을 위로 밀었다).
  3. 배정 정책 넷을 차례로 시도하고 프레임이 넘칠 때만 다음으로 간다(`mir_bc.policies`, `Snapshot`으로 되돌림). 정책마다 받는 꼴이
     달라서다. `pending_wants`: 다른 호출의 lead도 예약 칸을 피함(예제 명령이 가장 적어 첫째). `uncovered_needed`: 늦게 시작해 호출을
     가로지르는 주소 잡힌 지역(분석 밖)이 있으면 그 호출이 칸을 포기함(`addressed` 꼴을 받지만 늘 켜면 리뷰의 한계 근처 시험 1건이
     'too large'가 됐다).
- 리뷰(Fable): 실행 결과 차이 0(무작위 약 5,800개), 예약과 주소 잡힌 지역 규칙의 회귀(부모가 받던 프로그램이 'too large')를 찾음.
  반영 뒤 한계 근처 1,506개: 부모가 받은 것은 모두 받고 84건을 더 받음. 무작위(pad 1000) 1,200함수: 프레임 합계 -12 ~ -14%, 명령
  -4%, 커진 함수 17개(최대 +2,010, 큰 값 인자 호출 사이의 큰 지역). 시험 · 코퍼스 · 리뷰 재현에서 'frame too large' 대체는 트리도 거부하는 것만 남는다(`frame_too_large_error.cy`,
  `review_m4d`의 `e1` · `g1`). 예제 정규화 바이트코드 -8,204 명령. 생성기와 차등 스크립트는 리뷰 폴더 `review_m4e/fz`.
- M4b: 사용자 프로그램이 닿는 `error.MirUnsupported` 계열 B1 ~ B5.
  - B1 `never` 식: 값 자리의 `panic()`(필드 쓰기, 리터럴 필드, `^`, range 경계, `if` · `while` 조건, `never` 파라미터, 보간)은 호출을
    내리고 뒤 코드에는 0 값을 준다(`isNeverCall` · `lowerNeverAs` · `lowerUntilNever`). 시험 `functions/call_never_operands.cy`.
  - B2 · B3 크기 0 값: 크기 0 전역 읽기, `^e`, 캡처, 크기 0 `cunion`(`isVoid`). 시험 `functions/call_empty_reads.cy`.
  - B4 몸체 없는 마지막 case, `else` 앞 몸체 없는 case: sema 오류 'A `case` without a body falls through to the next one, but no `case` follows it.'
    (트리는 컴파일러 panic이었다).
  - B5 `cunion` · `[..N]T`의 `==`: sema 오류 '`U` has no `==` operator.'(트리는 코드 생성에서 'Unsupported comparison').
  - 리뷰(Fable): 재시도 루프는 결함 없음(모든 함수를 강제로 되돌려 다시 생성한 빌드로 전체 시험 통과). M4b 결함 하나:
    `^P{x=1, y=panic()}`이 컴파일러 crash(lift가 `init_zero`에 box를 얹음) → 고침. 시험: `call_never_operands.cy`에 `^` 아래
    리터럴, 재시도 경로를 실제로 타는 생성 프로그램 `call_frame_policy_1.cy` · `_2.cy`(첫 정책이면 `t1`이 넘침, 결과는 트리와 같음).
    리뷰가 남긴 것: N-100은 `[40]int` 크기에서도 정책에 따라 난다, 구조체 안 `cunion` 필드의 `==`는 아직 'Unsupported: U'(B5와
    문구가 다름, 부모와 같음).
- M4b 감사(2026-12-19): 남은 112곳을 줄 범위 넷으로 나눠 서브에이전트가 갈래마다 닿는 프로그램을 만들거나 막는 sema 검사를 찾았다.
  코퍼스(시험 · 예제 · std · 문서 · tars-agent의 `.cy` 1,787개)를 계측 빌드로 trace 있는 빌드 · 없는 빌드 각각 훑었다.
  - 닿은 것(모두 덮고 시험을 더함):
    - cstruct 리터럴이 생략한 `#[extern] fn` 필드의 0(`func_ptr` 상수). `docs/gen-docs.cy`의 `main`이 트리로 갔다.
    - `&[..N]T` → `Ptr[T]`: sema가 포인터에 `add`를 만들었다. 이제 `sema_ptr_index`처럼 정수로 더한다.
    - 호출이 아닌 `never` 값: `never` 파라미터 · 필드 · case payload, `Ptr[never]`의 `p.*`, `x := panic()`, `keep(panic())`의
      `T = never`. `lowerNever`가 호출은 내리고, 자리 읽기는 크기 0 읽기(`lowerVoid`, 포인터의 검사는 남음: `c.!a`)로 한다.
      `a == panic()`, `a < panic()`, `panic() == panic()`(트리는 컴파일 오류였음).
    - 크기 0 값: `^[0]int{}` · `^f()`(`void`) · 그런 값을 잡은 closure, cunion의 크기 0 · `never` case(상자 포함), 생략된
      `[0]T` 필드의 `init_zero`.
    - trace 없는 빌드(ReleaseSafe 등 배포 모드)에서만: 모든 case가 return하는 망라 `switch`로 끝나는 함수는 sema가 `ret`도
      `trap`도 붙이지 않아(`trap`은 trace 빌드만) 'end of body'로 조용히 트리로 갔다. 내장 `panic_oob` · `panic_unwrap_error`까지
      모든 프로그램에서. 이제 MIR이 `unreachable_`(trap)로 끝낸다. 인라인 본문 끝도 같다.
  - 닿지만 트리도 실패하는 기존 결함(n85): 람다 안에서 잡은 지역에 대입(`setCaptured`, 'error.Unsupported'), 잡은 `^T`의 `&`
    ('TODO: captured'). 고치거나 sema 오류로 바꾸는 일은 M5 전에 따로.
    → 2026-12-19 sema 오류로 닫음(N-85): 람다가 가진 참조 · 빌림 사본에 대입하거나 그 변수를 빌리면 컴파일 오류, `setCaptured`
    IR 삭제. 캡처 값은 이제 람다 안에서 정말 바뀌지 않는다(`mir_lower.isPlacePath`의 전제).
  - 나머지 약 95곳은 sema가 막는다(갈래마다 막는 검사의 위치를 보고서에 적음). `error.Unexpected`로 바꾸는 일은 M5에서 대체를
    지울 때 함께 한다: 지금은 `mir_lower`의 오류 집합이 할당 오류뿐이라, 바꾸면 잘못 가른 갈래가 트리 대체 대신 컴파일
    실패가 된다.
  - 리뷰(Fable): 높음 1(`^U.e([0]int{})`이 컴파일러 crash, `initFields`가 피연산자 없는 cunion을 못 받음) → 고침. 중간 1: 본문이
    never로 끝나는 함수(`fn mk() -> M: panic(..)`)를 인라인하면 호출 뒤 블록이 entry에서 닿지 않음(기존 결함, trace 빌드에서
    MIR 검증 panic) → 그런 함수는 인라인하지 않고(`inline_policy.check_inline`, 트리와 공용), `lowerIf` · `lowerForRange`는 조건 ·
    범위 뒤 블록이 없으면 멈춤. 낮음: `a < panic()`, `panic() == panic()`, void 자리의 never 값 → 고침. 남은 것: `switch`의
    대상이 `never`면 트리 · MIR 모두 실패.
  - 감사가 본 MIR 밖 결함(등록부 N-101 ~ N-103): `Dyn[T]` 값 파라미터 · 반환 · 지역이 sema를 지나 'TODO: Dyn' panic, `fn f(x Any)`를 `f(3)`로 부르면
    'Expected .generic_trait, found .generic.' panic, `float(panic())`의 'unsupported' · `i32(panic())`의 'Unsupported: never'
    문구, `s == panic()`(`str`)이 `@eq` 인자 오류, 구조체 안 `cunion` 필드의 `==`는 sema의 'Unsupported: U'.

1단계 마감 M5 트리 삭제(2026-12-20)

- 지운 것: `src/bc_gen.zig`, `build.zig`의 `-Dmir` 옵션과 `cy.UseMir`, `verify.sh` 17단계, `behavior_test.zig`의 `test_config.mir`
  조건 둘(`call_dest_address.cy` · `call_never_both_sides.cy`는 이제 모든 빌드), `chunk.zig`의 `cancel_sites` · `cancel_replay` ·
  `cancel_replay_last` · `cancel_replay_keeps` · `inline_ctx` · `inline_local_base` · `cold_depth` · `blockJumpStack`과
  `patchBreaks` · `patchForBlockJumps` · `patchJumpToCurPc` · `patchJumpCondToCurPc`, `emit.LocalSlot.kind`(`.addr_of`) ·
  `local_slot`, `InlineCount.pinned` · `ir.FuncBlock.bc_param_pinned`, 트리를 가리키는 주석.
- 대체 자리 둘은 컴파일 오류로: `mir_lower.reportUnsupported`(가장 안쪽 실패 노드 `fail_node`, 무엇이 실패했는지 `fail` ·
  `fail_type`), `mir_bc.reportFrameTooLarge`(넘친 자리 `Gen.too_large`, 인라인된 다른 청크의 노드면 함수 위치, 문구는
  `emit.frame_too_large_msg`로 트리 · `reserve_reg_at`과 공용). `mir_lower`의 112곳을 하나씩 `error.Unexpected`로 바꾸지 않은
  까닭: 오류 이름만 바뀌고 위치 · 사유를 잃는다. 지금은 내부 오류 문구에 갈래 이름과 타입이 남는다.
- 감사의 빈틈: `lowerFuncBlock`의 `func.type` 갈래가 `.extern_`(몸체가 있는 `#[extern] fn`)을 `-v` 출력 없이 `false`로 돌려
  트리로 보냈다(감사는 `-v`의 'stays on the tree IR'로 셌다). `types/cstruct_fn_field_zero.cy` · `ffi/ffi.cy` · lib 시험이
  'Internal error: no bytecode for the function'으로 드러냈다. 이제 `.func` 몸체로 내린다.
- 확인: `task test` 통과(behavior 1,633). 코퍼스 1,800개(`src` · `examples` · `docs` · tars-agent · cyber.nvim의 `.cy`)를 Debug와
  ReleaseSafe(trace 없음) 빌드의 `cyber compile`로 훑어 내부 오류 0, 'too large'는 그것을 기대하는 시험
  `functions/frame_too_large_error.cy` 하나(나머지 둘은 sema의 타입 크기 오류).
- `task verify` 16단계 통과(`8086228f`). 기본 모델 서브에이전트 리뷰(Fable은 한도): 회귀 없음. `.extern_` 몸체는 콜백 · 구조체 ·
  여러 스칼라 파라미터에서 트리와 출력이 같다. 반영: 템플릿 인스턴스는 쓰는 청크에서 생성돼 `reportFrameTooLarge`의
  `n.src() == c.id`에 걸려 함수 선언에 보고됐다 → 함수 노드의 소스와 비교(시험 `modules/frame_too_large_template_error.cy`).
  `reportUnsupported`는 다른 소스의 노드를 받아도 `addReport`가 `node.src()`로 소스를 골라 안전하다. 낡은 문서(INDEX, N-67 ·
  N-96 닫힘). 리뷰가 본 기존 결함(트리 때부터): N-104 몸체 있는 `#[extern]` 함수의 직접 호출, N-105 void 반환 extern 몸체의
  TinyCC C 오류.
