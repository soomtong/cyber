# 중간 IR(MIR) 도입 작업 계획

2026-12-14 작성. 상태: 0단계 끝, 1단계 · 2단계 인라인과 복사 전파 끝, 2026-12-18에 기본 경로가 됨(8절 "기본 전환"), 같은
날 wasm32도 덮음. 1단계의 나머지인 4절 "1단계 마감 마일스톤" M1 ~ M5는 2026-12-20에 끝났고, 트리 경로와 `-Dmir` 옵션은
그때 지웠다. 결정과 근거는 `docs/decisions/project_mid_ir.md`에 있다. 코드 이름은 `mir`로 정했다(7절 1). MIR의 꼴은
`src/mir.zig`가 기준이고 3절은 그 요약이다.

## 1. 목표와 비목표

목표

1. 트리 IR과 바이트코드 사이에 CFG 기반 중간 IR(MIR)을 둔다.
2. 흐름에 민감한 검사를 MIR 위의 데이터 흐름 분석으로 옮긴다. 초기화, move, drop 위치, borrow의 lifetime 검사가 여기에
   든다. 루프는 고정점으로 다룬다. 텍스트 판정(`countNames`, `codeText`, `followedByBreak`)과 IR 꼴 대조(`deepRef`)는
   걷어낸다.
3. bc_gen의 최적화(인라인, 레지스터 필드, 오프셋 접기)를 MIR 패스로 옮겨 코드 생성과 분리한다.
4. 미리 컴파일한 바이트코드(`project_precompiled_bytecode.md`)와 JIT 관문(`project_jit_gate.md`)이 열렸을 때 쓸 수 있는
   안정된 입력을 만든다.

비목표

- MLIR이나 LLVM 같은 외부 컴파일러 인프라에 의존하는 것.
- 1 · 2단계에서 언어의 의미나 진단 문구를 바꾸는 것.
- 컴파일 타임 실행(`cte.zig`, AST 직접 평가)과 VM(`vm.c`)의 구조를 바꾸는 것.
- 새 백엔드(JIT · 네이티브)를 만드는 것. MIR은 그 입력이 될 수 있을 뿐이다.

## 2. 지금 구조

~~~
AST ─(sema가 타입 검사와 함께 작성)─▶ 트리 IR ─▶ bc_gen.genAll ─▶ 레지스터 바이트코드 ─▶ vm.c
                                       │           (compiler.zig, `bcgen.genAll(self)`)
                                       └─ 함수 블록(`ir.FuncBlock`) 단위, `c.ir.func_blocks`
~~~

- 트리 IR: `src/ir.zig`(961줄). 문장 27종(`mainBlock` `funcBlock` `declare_local` `discard` `block` `pop_locals`
  `if_block` `switch_stmt` `loop_block` `forRangeStmt` `yield` `await_` `breakpoint` `suspend_` `ret` `ret_gen` `break_`
  `continue_` `trap` `set_local` `set_ret` `setCaptured` `set_field` `set_global` `set_deref` `release` `nop_label`), 식
  70종(산술 · 비교 · 캐스트, `and_op` · `or_op` · `case_cond`, `call` · `call_ptr` · `call_union` · `call_trait`,
  `retain` · `lift` · `lambda` · `captured`, `gen_next` · `gen_end` · `fiber_resume`, `unwrap_nz` · `address_of` ·
  `deref` 등).
- 코드 생성: `src/bc_gen.zig`(4,507줄). 목적지 제약(`Cstr`)과 결과(`GenValue`)를 주고받으며 트리를 내려가고 레지스터를
  잡는다. 다음 일도 함께 한다.
  - 인라인(`can_inline` · `inline_cost_fits` · `inline_sites`)과 `fold_rec_offset`
  - cancel pad 생성(`ByteCodeBuffer.cancel_table`)
  - 디버그 심볼과 재배치
- 흐름 분석: sema 안에 있다.
  - move는 `sema_move.zig`(1,130줄)가 맡는다.
  - borrow는 `sema_borrow.zig`(2,130줄) · `sema_alias.zig`(2,533줄)가 맡는다.
  - 분기 안의 move는 `Chunk.branch_moves` · `joinBranchMoves` · `spliceBranchEnd`(`sema_stmt.zig`)가 다룬다.
  - 루프의 borrow는 `checkLoopOwners` · `loopKeepsHeldBorrow` · `followedByBreak`가 다룬다.
- 소비자 밖의 경로: LSP는 `config.skip_codegen = true`로 sema만 돈다(`src/lsp/server.zig`). `cte.zig`는 AST를 직접
  평가한다.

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

- SSA가 아니라 place 기반이다. 그래서 borrow 검사를 자리(지역 변수 · 필드 · 원소) 단위로 할 수 있고, 바이트코드 레지스터
  슬롯과도 거의 1:1로 맞는다.
- lifetime은 `storage_live` · `storage_dead`로 표시한다. 트리 IR의 `block` · `pop_locals`가 하던 일이다. 소멸은
  `drop`으로, 참조 계수는 `retain` · `drop`으로 나타낸다.
- lifetime 표시는 블록마다 문장과 따로 둔다(`Block.marks`, 2단계 "컴파일 시간 셋째"). 몸체의 2/3가 표시라서, 문장만 보는
  패스가 표시를 건너뛰는 비용이 컸다. 출력기는 예전처럼 문장 사이에 섞어 찍는다.
- `call`의 `cancel` 간선은 지금의 cancel pad(호출 지점별 정리 코드)를 나타낸다. 정리 코드가 블록으로 보이므로, drop
  정리(drop elaboration) 패스가 분기와 취소 경로를 같은 방식으로 다룬다.
- generator와 fiber의 멈춤 지점(`yield` · `await_` · `suspend_`)은 terminator다. 프레임 배치는 1단계에서 지금과 같게
  둔다.
- 평가 순서는 lowering이 임시 지역 변수로 고정한다(`project_eval_order.md`의 왼쪽에서 오른쪽, `seqFlush`).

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

단계마다 서브에이전트의 코드 리뷰를 받아 반영하고, `task verify`(16단계)를 통과시키고, 이 문서와 `project_mid_ir.md`에
절을 더한다. 사용자에게 보이는 변화가 생기는 단계(3 · 4)는 `docs/releases/unreleased.md` · `docs/docs.md`에도 남긴다.

### 0단계: 준비 (동작 변화 없음)

1. 기준선을 측정한다. hyperfine과 ReleaseSafe 빌드로 재고 결과를 이 문서에 적는다.
   - 컴파일 시간: `use os` + `print(1)`, `print(1)`, `cyber compile` 큰 예제 2개.
   - 본문 시간: `src/test/bench/`(fib · for · string · heap · alloc · fiber).
2. bc_gen을 방출기와 트리 순회로 나눈다. 방출기는 op 쓰기, 재배치, 디버그 심볼, `cancel_table`, `inline_sites`, 타입
   준비와 vtable을 맡는다. 1단계의 MIR → 바이트코드 생성기가 이 방출기를 함께 쓴다.
3. 바이트코드 정규화 덤프 도구를 만든다. 함수별로 명령과 피연산자를 레지스터 번호와 절대 주소를 지운 형태로
   찍는다(`debug.dumpBytecode`, REPL `.bc`를 바탕으로). 1 · 2단계에서 생성 결과를 비교하는 데 쓴다.
4. MIR 데이터 모델(`src/mir.zig`)과 출력기(디버그용 텍스트 덤프), 검증기를 만든다. 검증기는 블록마다 terminator가
   하나인지, 지역 변수의 타입이 일치하는지, 도달 가능한지, 선언 전에 사용하지 않는지를 본다.
5. 열린 질문 7절의 1 · 2를 정한다.

완료 기준: 테스트와 verify가 통과하고, 기준선을 기록하고, bc_gen을 분리한 뒤 벤치와 컴파일 시간의 변화가 ±2% 안이다.

### 1단계: MIR 경유 코드 생성 (`-Dmir` 뒤, 2026-12-18부터 기본)

1. `src/mir_lower.zig`: 트리 IR의 함수 블록 하나를 Body 하나로 내린다. 닿은 함수만 내린다. core와 std의 본문도 지금처럼
   닿을 때만 내린다(`project_startup_compile_cost.md`). `FuncBlock.skip`은 건너뛴다.
2. `src/mir_bc.zig`: MIR을 바이트코드로 바꾼다. 블록은 역후위 순서(RPO)로 배치해서 루프 back-edge가 역방향 `JUMP`가 되게
   한다. interrupt와 fuel의 검사점이 역방향 `JUMP`와 `CALL`에 있기 때문이다. 레지스터는 지역 변수 슬롯을 그대로 쓰고,
   임시 값은 지금 bc_gen과 같은 방식으로 둔다.
3. `compiler.zig`의 `bcgen.genAll` 자리에서 빌드 옵션으로 두 경로를 가른다. 테스트는 `task test`를 두 번(기본 · `-Dmir`)
   돌린다.
4. 차이를 조사한다. 정규화 덤프로 함수별 명령 수를 비교하고, 늘어난 곳은 원인을 적는다.

완료 기준(기본으로 켜는 조건)

- behavior · lib · trace 테스트가 모두 통과하고 누수가 0이다.
- 스택 트레이스, panic 위치, `inline_sites`가 일치한다(trace 테스트).
- 벤치 본문 시간이 ±3% 안이고, 컴파일 시간 증가가 예산 안이다(5절).
- 그 뒤 기본으로 켜고, 한 릴리스 뒤에 트리 IR → 바이트코드 경로를 지운다.

1단계 마감 마일스톤(2026-12-18 추가). 기본 전환과 wasm32 덮기 뒤에 남은 일을 순서대로 둔다. M1 ~ M3은 동작을 바꾸지
않으므로 예제의 정규화 바이트코드가 같아야 하고, 트리를 삭제하기 전에 한다. M5는 2단계 4번("bc_gen 쪽 같은 최적화 코드를
지운다")도 끝낸다.

- M1 공용 부분 꺼내기: MIR이 `bc_gen.zig`를 코드로 부르지 않게 한다.
  - 코드 생성 드라이버(`genAll` · `genChunkInner`, 함수마다 MIR 먼저 · 트리 대체)는 `src/codegen.zig`로 옮긴다.
  - 인라인 정책(`can_inline` · `has_inline_attr` · 비용 세기 · 한도 상수 · `stmts_end_in_never`)은
    `src/inline_policy.zig`로 옮긴다.
  - 트리 전용 상태(`InlineCtx`, `CancelSite`, `inline_cost_fits`)는 트리에 남긴다.
- M2 방출기 정리: `bc_emit.zig`에서 트리의 레지스터 할당 층(`Cstr` · `GenValue` · `selectReg` · `pop_temp_value` ·
  `reserve_reg` · 블록 · 호출 마무리)을 트리 쪽 파일로 옮긴다. `bc_emit.zig`에는 두 경로가 함께 쓰는 방출(명령 인코딩,
  프레임 · 호출, 포인터 배치, vtable, 준비 · 마무리)만 남긴다.
- M3 명세 주석: MIR 코드의 주석에는 트리 함수를 명세로 가리키는 곳(`bc_gen.gen_x`와 같게)이 있다. 이것을 규칙 자체나
  결정 문서로 바꾼다.
- M4 남은 대체 덮기: `functions/call_large_struct_frame.cy`의 두 함수('large operand before a call')를 덮는다. 큰 값
  인자를 호출 칸에 바로 평가하면 된다. 이것까지 하면 네이티브와 wasm32 모두 대체가 0이다.
- M4c 프레임 격차: MIR이 생성 중에 프레임 한도를 넘으면 그 함수의 출력을 되돌리고 트리로 만든다(`mir_bc.Snapshot`,
  2026-12-18). 그래서 트리가 받는 프로그램은 그대로 받지만, 트리가 없으면 이 함수들은 'too large'다. `-v compile`의
  'frame too large'로 세고, M5 전에 0으로 만든다. 남은 꼴은 셋이다.
  - 덮이지 않는 포인터 임시(`&global`, `o.?`의 `unwrap_addr`, 주소 잡힌 지역 변수)가 호출을 가로질러 칸 배치를 깨는 것
  - `?Big`으로 감싼 호출 결과(`init_case`)
  - 인라인을 막은 뒤의, 전역 변수인 큰 인자
- M4b 코퍼스 밖의 미지원 분기: 코퍼스에서 대체가 0이어도 `mir_lower`에는 `error.MirUnsupported`가 111곳
  남는다(2026-12-18). 트리가 없으면 이것은 대체가 아니라 컴파일 실패다. 분기마다 갈라서, sema가 막아 닿지 않는 것은
  `error.Unexpected`(또는 assert)로 바꾸고, 사용자 프로그램이 닿는 것은 덮고 시험을 더한다. `-v compile`의 'stays on the
  tree IR'이 0인지와, 문서와 다른 저장소의 `.cy`로 확인한다.
- M5 트리 삭제(MIR을 기본으로 한 릴리스가 나간 뒤): `bc_gen.zig`의 트리 순회와 M2에서 옮긴 할당 층, `-Dmir` ·
  `cy.UseMir`, verify 17단계, 시험의 `test_config.mir` 조건, 문서의 `-Dmir=false` 언급을 지운다. 7절 6(CI 두 경로)도
  함께 닫힌다.

### 2단계: 최적화를 MIR 패스로

1. 인라인: `bc_gen`의 `can_inline` · `inline_cost_fits` 조건을 MIR 패스로 옮긴다. 인라인한 본문의 노드를 호출 지점으로
   기록하는 규칙(`project_bc_inline.md` 5번)은 지킨다.
2. 스칼라 치환(SROA): 레지스터에 놓인 레코드의 필드를 슬롯으로 바꾼다(`project_bc_register_fields.md`,
   `fold_rec_offset`).
3. 복사 전파, 상수 접기(바이트코드 단계 몫), 죽은 블록과 빈 블록 정리, 점프 이어 붙이기를 한다.
4. bc_gen 쪽 같은 최적화 코드를 지운다.

완료 기준: 벤치 본문 시간이 1단계와 같거나 낫고, 컴파일 시간이 예산 안이다. 바이트코드 생성기에 최적화 분기가 남지
않는다.

### 3단계: 데이터 흐름 틀, 초기화 · 이동, drop 정리

1. 데이터 흐름 틀(`src/mir_dataflow.zig`)을 만든다. 전진과 역방향, 비트셋 격자, 루프 고정점, 블록 단위 전이 함수를
   갖춘다.
2. 분석은 활성(liveness), 초기화 여부(maybe-init), move 여부(maybe-moved)다. move 여부는 place 단위로 보고 부분 move도
   포함한다(`project_partial_move.md`).
3. drop 정리 패스: 합류 지점의 maybe-moved 집합으로 간선에 `drop`을 넣는다. 지금의 `branch_moves` · `joinBranchMoves` ·
   `spliceBranchEnd`와, 반복 본문 · `switch` · `if` 언랩의 분기 처리가 이 패스 하나로 모인다.
4. shadow 모드: sema의 move 검사와 MIR 검사를 함께 돌려 진단(문구 · 위치)이 다른 경우를 모은다. 대상은 behavior 테스트
   전체와 저장소의 `.cy` 전체다. N-46 때 1,639개를 비교한 것과 같은 방식이다.
5. 바꾸기: 차이가 의도한 개선뿐이면 MIR 검사를 기본으로 하고 sema 쪽 장치를 지운다. 'was moved at L:C …' 같은 문구는
   그대로다.
6. 마지막 사용: 버퍼 재사용(`project_last_use.md` B)을 텍스트 세기 대신 활성 분석으로 판정한다.
7. LSP: `skip_codegen`이어도 MIR lowering과 검사는 돈다. 바이트코드 생성만 건너뛴다.

완료 기준: 진단 차이 목록이 비거나 사용자가 승인한 개선만 남는다. 컴파일 시간이 예산 안이다. `countNames`의 move ·
재사용 쪽 호출이 없어진다.

### 4단계: 빌림 검사를 MIR로 (비어휘적 수명)

1. 대출(loan) 집합을 두고, 영역을 프로그램 지점의 집합으로 두는 NLL 꼴로 만든다. 루프 back-edge는 고정점으로
   다룬다(N-46이 버린 안을 정식으로).
2. 쓰기와 무효화 검사를 place 경로로 한다(`&` · `&&`의 구분, `project_borrow_mutability.md`).
3. 함수 경계: `scope` 함수가 돌려주는 borrow(`project_alias_exclusivity.md`)는 서명 요약으로 둔다. 범위는 0단계 조사
   뒤에 정한다.
4. 실행 시간 검사(전역 변수 · `^T` 뒤 자리, `project_alias_exclusivity.md`)는 그대로 둔다. 정적으로 증명되는 곳의 표시를
   줄이는 것은 별도 항목으로 남긴다.
5. shadow 모드를 거쳐 바꾼다(3단계와 같은 절차). 걷어낼 대상은 `checkLoopOwners` · `loopKeepsHeldBorrow` ·
   `followedByBreak` · `countNames` · `codeText`와 `deepRef`의 꼴 대조다.
6. 등록부를 다시 검토한다. `[]T` 사본과 slice가 버퍼를 공유하는 문제(N-56 · N-61)는 설계 문제라 MIR만으로 닫히지 않는다.
   MIR의 place 정밀도로 무엇이 가능해지는지 따로 적는다.

완료 기준:

- behavior 테스트의 borrow 오류 시험이 같은 문구와 위치로 통과한다.
- 리뷰용 재현(등록부 N-항목의 재현 파일)이 막힌다.
- 오탐 목록(`project_borrow_model.md` "남은 오탐")이 줄어든다.
- 텍스트 판정 함수가 소스에 없다.

### 5단계: 후속 소비자 (각각 별도 결정)

- 미리 컴파일한 바이트코드와 캐시(`project_precompiled_bytecode.md`): 캐시 단위를 절대 주소가 있는 바이트코드 대신 MIR로
  할지 비교한다.
- 빌드 때만 도는 최적화(`-O`): 도달하지 않는 함수를 제거하고 mov 사슬을 합친다.
- JIT 관문(`project_jit_gate.md`)이 열리면 MIR을 입력 후보로 함께 본다.

## 5. 시작 비용 예산

- 기준: 0단계 측정값. `use os` + `print(1)`(2026-12 HANDOFF 기준 8.6 ms)와 `print(1)`을 본다.
- 1단계: 컴파일 시간 증가를 5% 이하로 한다. 넘으면 기본으로 켜지 않고 원인(할당, 블록 수, 중복 순회)을 줄인다.
  - 조정(2026-12-18, 사용자 결정): 기본으로 켜는 조건을 startup(`use os` + `print(1)`, `print(1)`) +10% 이하로 바꿨다.
    2단계까지 한 뒤 startup은 +9%, `cyber compile` 큰 예제는 +26 ~ +37%였다. 더 든 시간이 내리기 · 배정 · 합치기 ·
    방출에 고루 퍼져 있어서 미세 최적화로는 5%에 닿지 않는다(8절 "기본 전환"). 대신 본문 시간의 이득(for −9%, heap
    −10%)과 트리 경로 삭제를 얻는다. 3 · 4단계의 예산(단계 전 대비 5%)은 그대로다.
- 3 · 4단계: 분석이 더해지는 만큼 sema에서 빠지는 일이 있으므로 단계 전 대비 증가를 5% 이하로 한다. 사용자 소스가 큰
  경우(`cyber compile` 큰 예제)를 함께 본다.
- 방법: Body마다 arena를 두고, 블록과 지역 변수 배열은 연속 메모리에 두고, 비트셋은 지역 변수 수에 맞춘 고정 폭으로
  한다. 닿은 함수만 내린다.

## 6. 위험

| 위험 | 대응 |
| --- | --- |
| 진단 문구 · 위치가 바뀌어 시험 · 문서 · 에이전트 안내가 어긋남 | shadow 모드에서 문구 · 위치를 비교하고, 노드를 MIR에 그대로 싣는다 |
| 검사점 배치가 바뀌어 fuel 소비 · interrupt 반응이 달라짐 | RPO 배치, 루프 back-edge는 역방향 `JUMP`. `vm_interrupt` 시험과 fuel 시험을 단계마다 돌린다 |
| 제너레이터 · fiber · cancel pad 경로의 정리 순서가 바뀜 | 소멸 순서를 로그로 비교하는 기존 시험(`memory/move_branch.cy` 등)과 `fiber` 벤치 · 시험 |
| REPL `persist_main`의 지역 이월 | main 블록 lowering에서 이월한 지역 변수를 매개변수처럼 다룬다. REPL 시험 |
| 함수 본문 크기 한계(점프 오프셋, 지역 256, `project_compiler_limits.md`) | MIR → 바이트코드에서 같은 검사와 같은 오류 문구 |
| 두 경로를 오래 함께 유지(옛 JIT · C 백엔드가 썩은 이유) | 단계마다 기본 전환 뒤 한 릴리스 안에 옛 경로 삭제. 새 opcode는 MIR 경로에만 |
| 1.0 전 언어 변경이 계속됨 | 1 · 2단계는 의미를 바꾸지 않으므로 언어 작업과 병행 가능. 3 · 4단계는 borrow 규칙 변경과 겹치지 않게 일정 조율 |

## 7. 열린 질문

1. ~~코드 이름~~: `mir`로 정했다(사용자, 2026-12-14). 내부 이름이라 Rust MIR · Makarov MIR과 겹치는 것은 문제 삼지
   않는다.
2. ~~트리 IR을 만드는 자리~~: 1 · 2단계는 지금처럼 sema 안에서 만든다(2026-12-14). MIR lowering은 트리 IR만 읽으므로 이
   선택과 무관하다. 3단계(move 검사 이전)를 시작할 때 sema에서 빠지는 일을 보고 다시 묻는다.
3. move 검사의 오류 보고를 sema에 남길지, 전부 MIR로 옮길지. 이 검사는 전진 검사라 지금도 정확하다.
4. `scope` 함수 경계의 borrow 요약을 어떤 형식으로 할지(4단계).
5. MIR을 캐시와 배포 단위로 쓸지(5단계, `project_precompiled_bytecode.md`).
6. ~~`-Dmir` 기간 동안 CI(`project_fork_release_ci.md`)에서 두 경로를 모두 돌릴지~~: M5에서 트리를 지워
   닫혔다(2026-12-20).

## 8. 진행 기록

### 0단계 (2026-12-14)

측정 환경: M1 Max, ReleaseSafe, `src/tools/bench_baseline.sh <cyber> <out>`. hyperfine은 `-N -w 3 -r 30`으로 돌렸고,
본문 시간은 `time:`의 중앙값이다(15회, alloc은 5회). 기준 커밋은 `5bb595b6`이다.

| 항목 | 기준선 `5bb595b6` | bc_gen 분리 뒤 |
| --- | --- | --- |
| `print(1)` | 8.0 ± 0.7 ms | 8.1 ± 0.9 ms |
| `use os` + `print(1)` | 9.6 ± 0.4 ms | 9.7 ± 0.5 ms |
| `cyber compile examples/port_scanner.cy` | 25.1 ± 1.0 ms | 25.2 ± 1.0 ms |
| `cyber compile examples/fmt.cy` | 23.9 ± 0.8 ms | 24.4 ± 1.1 ms |
| fib · for · string/index | 21.1 · 27.8 · 54.7 ms | 21.0 · 27.7 · 54.6 ms |
| heap · alloc · fiber | 20.1 · 542.6 · 20.2 ms | 20.0 · 545.1 · 19.7 ms |

분리 뒤의 차이는 모두 σ 안이다. 67개 예제의 정규화 바이트코드가 분리 전과 같으므로(아래 3) 생성된 코드에는 차이가 없다.

1. 기준선: 위 표를 기준선으로 한다. `use os` + `print(1)`은 HANDOFF의 8.6 ms보다 크게 나왔지만, 같은 날 두 번 잰 값(9.7
   · 9.6 ms)이 일정했다. 비교는 늘 같은 세션에서 두 바이너리를 번갈아 잰다.
2. bc_gen 분리: `src/bc_emit.zig`(약 1,500줄)가 방출기이고, `bc_gen.zig`(약 3,100줄)에는 트리 순회와 그에 묶인 것만
   남는다.
   - 방출기가 맡는 것: 레지스터와 프레임(`Proc` · `Block` · `reserve_reg` · `pop_regs`), 포인터
     배치(`ptr_layout_builder` · `ptr_table`), 호출과 반환(`beginCall` · `endCall` · `pushCall`), 재배치, 함수 심볼과
     vtable, `genAll`의 앞뒤(`prepareAll` · `finishChunk` · `finishAll`).
   - 트리 순회에 묶인 것: 인라인 `InlineCtx`, cancel pad 재생 `CancelSite` · `gen_cancel_pads`, `pushRelease`. cancel
     pad는 지금 트리 IR 문장을 다시 생성하는 방식이라 트리 쪽에 두었다. MIR에서는 `cancel` 간선의 블록이 된다.
3. 정규화 덤프: `src/tools/bc_norm.py`가 `cyber compile` 출력에서 pc, 레지스터 번호, 점프 대상, 함수 id, 9자리 이상의
   상수(주소 · 해시)를 지우고 함수 이름으로 묶는다. 명령은 `norm` · `count` · `diff OLD NEW`다. 디버그 빌드는 `.nops` ·
   `.trap`을 더 내므로 같은 최적화 모드끼리 비교한다.
4. MIR 모델: `src/mir.zig`에 있다. 시험은 `src/lib_test/mir.zig`(`task test:lib FILTER=MIR`)다.
   - 자료형은 `Body`(arena), `Local`(0은 반환값, 이어서 매개변수), `Place` · `Proj` · `Operand` · `Rvalue` · `Stmt` ·
     `Terminator`다.
   - 함수는 `reversePostorder`, 텍스트 출력 `write`, 검증기 `verify`다. 검증기는 모양, 타입, 도달 가능성을 보고,
     저장소가 살아 있는지를 전진 must 분석으로 고정점까지 돌려 확인한다.
5. 열린 질문 1 · 2를 정했다(7절).

Fable 리뷰(2026-12-14)를 반영한 것

- 블록 배치 `mir.layout`: 첫 후속을 바로 뒤에 놓고, cancel pad와 deinit 블록은 본문 뒤에 놓는다. 지금
  `gen_cancel_pads`와 같은 자리다.
- `is_zero`는 `bool`이다.
- cancel의 세 상태(`none` · `keep` · `pad`)와 `cancel_return`을 두었다.
- 모델에 없던 것을 채웠다: closure 지역 변수와 `captured` · `variant` 투영, `global_addr` · `lift` · `trait_obj` ·
  `func_union` · `undef`, `breakpoint`, `return_gen`, yield의 `end` · `ret_opt_t` · `deinit`, 인라인 site 번호.
- `bc_norm.py`가 이름이 같은 함수를 구분하고, 레지스터 번호와 함수 안의 점프 번호를 다시 매긴다.
- `finishChunk`가 트리 IR 대신 함수 목록을 받는다.

1단계로 넘긴 것

- 방출기 경계에 트리 쪽 의존이 남아 있다. `reserve_reg`가 `c.inline_ctx`를 읽고, `reserveFuncSlots` ·
  `pushFuncBlockCommon`이 `ir.FuncParam`을 받는다. cancel site 스냅샷과 `cancel_table` · `inline_sites` 기록은
  `bc_gen`에 있다. `mir_bc`를 쓸 때 쪼갠다.
- 검증기가 보지 않는 것이 있다. 호출 인자와 서명, `switch`의 값 타입과 중복, `field`의 offset 범위, 반환할 때 남은 live
  지역 변수다. 타입 검사는 포인터 동일성으로 한다. 그래서 트리 IR이 타입이 다른 대입을 내는 곳이 있으면 lowering 초기에
  드러난다.
- `index` 투영은 지역 변수만 받는다. 상수 인덱스는 임시 값이 필요하다. vector 밖의 인덱싱은 지금처럼 호출로 남는다.
- 덤프가 피연산자를 찍지 않는 op(`mov_n` · `const_32` · `fn_vm` · `imod` · `i2f`)의 차이는 정규화 비교로 보이지 않는다.

### 1단계 (2026-12-14 시작, 진행 중)

첫 조각: `-Dmir` 빌드 옵션(`cy.UseMir`), `src/mir_lower.zig`(트리 IR → MIR), `src/mir_bc.zig`(MIR → 바이트코드).
`bc_gen.genFuncBlock`이 함수마다 MIR을 먼저 시도하고, lowering이 덮지 못하면 그 함수만 트리 경로로 생성한다. 함수의
머리와 꼬리(id 헤더, 매개변수, `chk_stk`, 프레임 크기 패치)는 `emit.beginFunc` · `emit.endFunc`로 옮겨 두 경로가 함께
쓴다.

덮는 범위

- 함수 본문만 덮는다. main 블록, 람다, generator는 제외한다. 반환값, 매개변수, 지역 변수, 임시 값이 모두 스칼라(`bool`,
  정수, 실수)여야 한다.
- 문장: `declare_local` · `set_local` · `set_ret` · `ret` · `discard` · `if_block` · `loop_block` ·
  `forRangeStmt`(`step_by` 포함) · `block` · `break_` · `continue_` · `pop_locals` · `trap` · `nop_label`.
- 식: 지역 변수, 상수, 스칼라 산술 · 비트 · 비교(`cmp`, `binary_op`의 `==` · `!=` · `**` · `^`), 단항, 캐스트(`trunc` ·
  `zext` · `sext` · `f2i` · `i2f` · `bitcast`, 실행 시간 검사 없는 `cast`), 사용자 함수와 호스트 함수의 직접 호출.
- cancel pad: 호출의 `cancel` 간선으로 나타낸다. pad 문장을 그 지점의 지역 변수 대응으로 한 번 내리고, 머리와 지역 변수
  대응이 같으면 공유한다. pad의 `ret`은 `cancel_return`이 된다. `bc_gen.gen_cancel_pads`처럼 본문 뒤에 놓고
  `cancel_table`에 pc 순으로 넣는다. `.keep`도 같다.
- 트리 경로가 인라인할 호출(`bc_gen.can_inline`)이 있는 함수는 트리 경로에 남긴다. MIR에 인라인이 생기는 2단계까지
  성능을 잃지 않으려는 것이다.

lowering의 규칙

- 트리 IR의 지역 변수 id는 `pop_locals`와 블록 끝에서 돌려받는 슬롯이다. 그래서 스택(`ir_locals`)으로 MIR 지역 변수에
  대응시킨다. `declare_local`마다 새 MIR 지역 변수를 만든다.
- 블록 끝, `pop_locals`, `break` · `continue`에서는 떠나는 지역 변수에 `storage_dead`를 둔다. 임시 값은 그 문장 끝까지
  산다. `if` 조건의 임시 값은 두 후속 블록의 머리에서 끝난다.
- `break` · `continue`의 `block_offset`은 scope 스택의 위치다. 이 스택은 트리 생성기의 `pushBlock` 깊이(함수, `if` ·
  `switch` 분기, 루프, `block`)와 같다. 루프 출구는 첫 `break`에서 만든다. `break` 없는 루프의 뒤에는 도달하지 않는다.
- 같은 목록에서 `ret` · `break` · `continue` · `trap` 뒤에 오는 문장은 내리지 않는다. 트리 경로는 이것을 죽은 코드로
  생성했다.
- `if !x`는 `x`를 거짓으로 시험한다(`switch x [0 => then]`, 바이트코드는 `jump_t`). `if`의 본문이 첫 후속이라
  `mir.layout`이 바로 뒤에 놓는다.
- 범위 `for`의 카운터는 넘침 없는 `wadd`(트리 경로의 `add_i16`)로 늘린다. `step_by`는 `wsub` · `ult`로 남은 거리를 잰다.

바이트코드 생성(`mir_bc`)

- 레지스터: 반환값은 0이고 매개변수는 호출 규약의 자리다. 다른 지역 변수는 매개변수 뒤에서 저장소 lifetime의 간섭으로
  배정한다. 블록 머리의 may-live 집합(전진 합집합, 고정점)을 구해, 같은 지점에 함께 살 수 있는 쌍을 간섭으로 둔다.
  그리고 지역 변수 순서대로 이웃이 쓰지 않는 가장 낮은 레지스터를 고른다.
- 지역 변수 위에는 명령에 필요한 상수의 임시 레지스터와 호출 프레임(반환값, 호출 정보 4칸, 인자)을 둔다. 호스트 함수
  호출의 오류 집합 검사(`push_chk_err_set`)도 같다. 결과를 버리는 호출도 반환 칸을 잡는다. 피호출자가 `base` 아래에 쓰기
  때문이다.
- 블록 배치는 `mir.layout`을 따른다. 다음 블록으로 가는 `goto`에는 점프가 없다. 앞으로 가는 점프는 대상이 놓일 때
  고치고, 뒤로 가는 것은 역방향 `jump`(검사점)다. `jump_t` · `jump_f`는 앞으로만 간다. 그래서 대상이 뒤쪽이면 반대
  시험으로 역방향 `jump`를 건너뛴다.
- 오른쪽 피연산자가 상수인 `add` · `wadd`는 `add_i16`(`_ovf`)이 되고, `and_`는 `and_64`가 된다. 비교와 나눗셈의 폭
  확장은 트리 경로처럼 피연산자 레지스터에서 제자리로 한다.
- trace 빌드는 내린 몸체마다 `mir.verify`를 돌리고, 문제가 있으면 MIR 덤프와 함께 panic한다. `-v`로 실행하면 트리 경로에
  남은 함수와 그 미지원 사유(reason, 덮지 못한 첫 트리 IR 노드)를 찍는다.

확인(2026-12-14, Debug)

- `zig build test -Dmir`: behavior 1,570개와 trace · lsp · cli 시험이 통과했다. lib 시험 하나("Bytecode inlining of
  functions with loops.")가 실패해서, 인라인할 호출이 있는 함수를 트리 경로에 남기게 했다.
- 67개 예제의 정규화 바이트코드: 코드가 달라진 함수는 예제마다 10 ~ 54개다. 명령 수는 모든 예제에서 줄었다. 죽은 `ret` ·
  `trap`과 범위 `for`의 카운터 복사가 빠졌기 때문이다.

Fable 리뷰(2026-12-14)를 반영한 것

- 상수 적재: `const_32`는 아래 32비트만 쓴다(`const_16`은 칸 전체에 0으로 넓혀 씀, 2026-12-18 바로잡음). 그래서 64비트
  타입(`r64` 등)의 65536 이상은 `const_64`로 적재한다. 값이 아니라 타입 크기로 고른다. 고치기 전에는 `r64` 덧셈이 위
  32비트에 쓰레기를 남겼다.
- 상수 오른쪽 `add`의 `add_i16`: 트리 경로처럼 64비트 상수에만 쓴다. `i8`의 -1(`const8` 255)이 즉시값 +255가 되어 거짓
  'Integer overflow.'가 났다.
- 넘침 검사, 실수 폭, `asr` 폭은 결과 타입으로 정하고, 확장 폭은 피연산자 타입으로 정한다. 트리 경로와 같은 기준이다.
- `f64` `**`는 받지 않는다. 트리 경로에도 opcode가 없다. `if` 본문을 가리키는 `break`도 받지 않는다. 종결자 없는 블록이
  되기 때문이다.
- cancel pad: pad 안의 호출은 `.keep`이다(트리 경로의 `cancel_replay_keeps`). pad 안의 `nop_label`은 건너뛴다. pad가
  지역 변수를 덮어써도 지역 변수 대응을 내용째 되돌린다.
- 시험: 인라인되는 작은 함수는 호출 지점에서 트리 IR로 펼쳐지므로 MIR 코드가 실행되지 않는다. 그래서 매개변수를 9개로
  두어 인라인을 막은 `src/test/functions/call_no_inline_scalar.cy`를 더했다. MIR 코드를 넓게 실행하려면 인라인을 끄는
  시험 옵션이 필요하다.
- 남긴 우려: 블록 배치가 달라서, 아주 큰 함수에서는 'Function body too large'가 한쪽에서만 날 수 있다. 포인터 지역
  변수를 덮을 때 `add_mul_i16`(넘침 검사 없음)과 결과 타입이 다른 `add`를 다시 본다.

두 번째 조각(2026-12-14): `switch`, 포인터 지역 변수, 원소 주소, `-Dno-inline`

- `-Dno-inline`(`cy.NoInline`): `bc_gen.can_inline`이 늘 거짓이라 작은 함수도 자기 코드를 실행한다. 그래서
  `zig build test -Dmir -Dno-inline`이 MIR 코드를 넓게 돈다. 인라인을 검사하는 lib 시험 셋은 이 옵션에서 건너뛴다. 이전
  조각이 더한 `functions/call_no_inline_scalar.cy`가 behavior 목록(`behavior_test.zig`)에 빠져 있어서 이번에 등록했다.
- `switch_stmt`: 조건마다 그 문장(`CaseCond.body_head`)을 내리고 값을 시험한다.
  - 일치하면 `match` 블록을 거쳐 본문으로 간다. `match` 블록은 조건의 임시 값을 끝낸다. 어긋나면 다음 조건으로 간다.
  - `fallthrough` 분기의 일치는 다음 본문으로 모은다. 분기 본문은 scope 하나이고, `break` 깊이 계산에 들어간다.
  - `else` 뒤의 분기는 실행되지 않으므로 내리지 않는다. `else`로 가는 `fallthrough`와 마지막 분기의 `fallthrough`는 트리
    경로에 남긴다.
  - `and` · `or`는 sema가 이미 `if` · `block` · `break`로 풀어 두어 따로 할 일이 없었다.
- 포인터 지역 변수(`&T` · `&&T` · `Ptr[T]`, 8바이트)를 다음처럼 내린다.
  - `address_of`(지역 변수)는 `borrow`(`addr`)가 되고, `&p.*`는 `p`가 된다. `(&x).*`는 `x`다.
  - `deref`는 place `p.*`(`load`)가 되고, `set_deref`는 `p.* = v`(`store`, 포인터를 먼저 평가)가 된다.
  - 포인터 산술, 비교, 단항은 받지 않는다(트리 경로).
  - `switch`의 제어 값이 `&T` 지역 변수(`control`)라서, 스칼라 `switch`도 이것이 있어야 덮인다.
- 호출 지점의 포인터 배치(`mir_bc.setSiteLayout`): 호출마다 `ptr_layout_builder`를 다시 만든다. 여기에는
  매개변수(`beginFunc`가 표시)와, 그 지점에서 저장소가 살아 있을 수 있는 지역 변수가 들어간다. 뒤의 것은 블록 머리의
  may-live 집합에서 시작해 문장을 따라 갱신한다. 레지스터를 나누는 지역 변수들은 살아 있는 구간이 서로 겹치지 않으므로
  한 지점에서 한쪽만 표시된다. 시험이 스택 이동을 겪는지도 확인했다. 포인터 배치를 끄면
  `functions/stack_grow_local_borrow.cy`가 해제된 스택을 읽어 깨진다.
- `offset` rvalue: `a + i * k`(0 < k ≤ 65535, `mul` 또는 넘침 없는 `imul`)는 넘침 검사 없는 `add_mul_i16` 하나가
  된다(`bc_gen.gen_add`). 처음에는 `add_ovf`로 내려서 트리 경로와 의미가 달랐다(`Ptr.+`).

Fable 리뷰(2026-12-14)를 반영한 것

- `p.* = f()`: 호출 결과는 지역 변수에만 쓰므로 임시 값을 거친다. 전에는 `placeReg` assert였다.
- 호출 인자의 평가 순서: 트리 경로는 인자를 차례로 슬롯에 복사하므로, 지역 변수 인자는 뒤 인자가 실행되기 전에 읽힌다.
  MIR은 지역 변수를 place로 넘겨 호출 직전에 읽었다(`two(x, setp(&&x, 7))`가 7003 대 1003). 이제 코드를 실행할 수 있는
  인자 앞의 지역 변수는 임시 값으로 복사한다. 이항 연산(`x + setp(&&x, 7)`)은 트리 경로도 늦게 읽으므로 그대로 둔다.
- `&p.*`의 타입이 `p`와 다를 때(`&&T` · `Ptr[T]` → `&T`, `switch p.*`의 제어 값)는 `bitcast`를 쓴다.
- 제어 값이 좁은 정수일 때의 범위 분기는 트리 경로에 남긴다. `cmp`의 두 피연산자 타입이 다르기 때문이다(`i8`과 `int`
  상수).
- 포인터 배치: cancel pad의 시작 pc에도 항목을 둔다. 취소된 프레임이 그 pc에서 기다리기 때문이다(`gen_cancel_pads`).
  호출 프레임의 인자 슬롯도 표시한다. 호스트 함수는 자기 배치가 없기 때문이다. 배치는 호출마다 늘 다시 만들어 이전
  호출의 인자 표시가 남지 않게 한다.
- `isScalar`는 `^T`(계수되는 포인터)를 받지 않는다.
- 회귀 시험은 `functions/call_ptr_place_order.cy`다. 리뷰가 찾은 트리 경로의 기존 버그 둘은 등록부에 있다. `fallthrough`
  분기 바로 뒤가 `else`인 `switch`의 문제(N-62)와, 지역 변수를 선언하는 분기 뒤에 범위 분기가 오는 `switch`의
  문제(N-63)다.

확인(Debug, 예제 셋 `fmt` · `port_scanner` · `collatz`, `-Dmir` 인라인 켬)

- 트리 경로에 남는 미지원 사유: 반환 타입은 1,021 → 745, 매개변수 타입은 727 → 157로 줄었다. 다음은 인라인할 호출 308,
  `field` 191, 지역 변수 선언 121, `lift` 69다.
- 정규화 바이트코드 명령 수: 28,295 → 28,241 · 32,005 → 31,930 · 8,044 → 8,002. 늘어난 함수는 `Ptr[T].+`(+2, 캐스트 임시
  값의 `mov` 두 개, 아래 "남은 것" 2)와 `int.umul` 등 캐스트 함수뿐이다.

세 번째 조각(2026-12-14): 정리가 필요 없는 구조체

- 값 타입(`mir_lower.isValue`): 스칼라이거나 다음을 모두 만족하는 구조체다. 관리되지 않고(`isManaged` 아님, `drop`이
  없음), 복사 생성자가 없으며, 필드가 모두 값 타입이다. 반환값, 매개변수, 지역 변수, 임시 값, 호출 인자와 결과에 쓴다.
  옵션 · choice · 문자열 · `^T`는 아직 트리 경로다.
- place(`lowerPlace`): 지역 변수, place의 `field`, `p.*`(포인터 place 또는 포인터를 담은 임시 값)이고, `(&x).*`는 `x`다.
  포인터 뒤의 필드는 `p.*.f`다(`bc_gen.fold_rec_offset`과 같음). 마지막 `deref` 뒤의 필드 오프셋 합이 65535를 넘으면
  트리 경로로 간다. 다른 식은 임시 값에 계산하고 그 임시 값이 place가 된다. `set_field`는 받는 쪽 place를 먼저 만들고
  값을 계산한다(`gen_set_field`).
- `init`(구조체만)은 `aggregate.init`이 되고, `init_zero`는 `aggregate.init_zero`(주소로 `memsetz`)가 된다.
- 바이트코드(`mir_bc.locate`): 지역 변수는 구조체를 메모리 배치 그대로 레지스터에 둔다. 그래서 레지스터 경계에 놓이고
  크기가 8의 배수인 필드는 레지스터 `base + offset / 8`이다(`bc_gen.local_field_reg`). 다른 필드는 지역 변수의 `addr`를
  임시 레지스터에 두고 `load` · `store`로 다룬다. `p.*`와 그 필드는 포인터 레지스터로 `load` · `store`한다(오프셋 포함).
- `init`의 생성(`genInit`): 피연산자를 모두 읽은 뒤에 필드를 쓴다. 목적지 레지스터와 겹치는
  피연산자(`s = {x=s.y, y=s.x}`)는 임시 값으로 복사한다. 필드가 모두 레지스터 단위면 레지스터로 옮기고, 상수는 필드
  자리에 바로 쓴다. 아니면 `addr` 뒤에 `push_struct_init_to`를 낸다(빈틈은 0으로).
- 평가 순서: 호출과 `init`의 피연산자는 `lowerArgs`가 같은 규칙으로 내린다. 코드를 실행할 수 있는 피연산자 앞에서
  place를 읽는 피연산자(지역 변수, 필드, `p.*`)는 임시 값으로 복사한다(`two(s.x, setx(&&s, 7))`,
  `{x=s.x, y=setx(&&s, 7)}`).
- 값 넘기기 대입 접기(`mir_bc.forwardLen`): 임시 값을 만든 바로 다음 대입이 그 임시 값을 옮기기만 하면, 값을 마지막
  place에 바로 만든다. `b = move a`, 같은 크기의 `b = bitcast move a`, 이어진 사슬이 여기에 든다. 트리 경로가 `bitcast`
  너머로 목적지를 넘기는 것과 같다(`gen_bitcast`). 값의 타입은 처음 임시 값의 것이라 넘침 검사 폭이 바뀌지 않는다.
- `offset` rvalue에 결과 타입을 두고, 밑과 인덱스의 8바이트 재해석(`as[int] self.ptr`)은 벗겨 낸다(`stripBitcast`). 둘이
  없으면 `[]T.@index_addr`의 명령이 3개 늘었다.
- 시험은 `functions/call_struct_places.cy`다.

Fable 리뷰(2026-12-14)를 반영한 것

- 받는 쪽 포인터를 읽는 시점: `h.p.n = seth(&&h, b)`(`seth`가 `h.p`를 바꿈)에서 MIR은 `h.p`를 오른쪽 값보다 먼저 임시
  값에 읽었다. 트리 경로는 저장할 때 레지스터에서 읽는다(`gen_set_field`, `gen_set_deref`).
  - 이제 포인터가 place(지역 변수, 필드, `p.*`)이면 임시 값을 만들지 않고 place 안에 `deref`를 둔다(`lowerDerefOf`).
    그래서 `deref`는 투영의 어디에나 올 수 있다. `mir_bc.locate`는 레지스터에 있는 포인터는 그 자리를 쓰고, 메모리에
    있는 포인터는 임시 레지스터에 읽어 쓴다.
  - `h.p.n += x`는 옛 포인터에서 읽고 새 포인터에 쓴다(트리 경로와 같음). 트리 경로의 인라인 몸체는 또 다르게
    읽는다(등록부 N-64).
- 리뷰의 나머지 시험(무작위 구조체 프로그램 300개, 패킹 필드, 포인터 뒤 필드, init 겹침, 평가 순서, 스택 이동)은
  일치했다.

확인(Debug, `-Dmir` 인라인 켬)

- 예제 셋 `fmt` · `port_scanner` · `collatz`에서 트리 경로에 남는 미지원 사유: 반환 타입은 745 → 676, 매개변수 타입은
  157 → 84, `field`는 191 → 0이다. 인라인할 호출은 308 → 447로 늘었다. 더 깊이 내려가서 만나는 것이다. 그 밖에 `call`
  73, `bitcast` 49, 지역 변수 선언 46이 있다.
- 67개 예제의 정규화 바이트코드(직전 `-Dmir` 대비, 예제별 합): 913,249 → 908,520(-4,729). 늘어난 함수는 17개(+1 ~
  +3)이고 모두 호출 지점이다. 인자를 임시 값에 계산한 뒤 인자 칸으로 `mov`하고(트리 경로는 칸에 바로 계산), 호출 결과를
  임시 값으로 옮긴 뒤 쓴다(`Frac.+`, `IpAddr.<`, `@destruct[^Dyn[T]]`). 아래 "남은 것" 2에서 다룬다.

네 번째 조각(2026-12-14): 관리되는 값

- 덮는 타입(`mir_lower.isValue`): 스칼라, `^T`, 그리고 구조체 전부다. 정리가 필요하거나 복사 생성자가 있는 구조체도
  든다. 트리 IR이 ownership을 `release` 문, `retain` 식, 소멸자와 복사 생성자 호출로 이미 드러내 두었다. 그래서 MIR의
  복사와 move는 비트 복사이고, 필드 타입은 그 필드를 읽는 자리(`lowerOperand`)에서만 본다. 옵션 · choice · `Result` ·
  벡터 · 함수 값은 아직 트리 경로다.
- `drop`을 문장에서 terminator로 옮겼다(Rust MIR의 `Drop`처럼). 마지막 `release`는 소멸자를 이 프레임 아래에서 부르는
  호출이다. 스크립트 코드인 소멸자(`sema_call.destructMayRunScript`)는 fiber를 멈출 수 있어서 cancel pad 간선이
  필요하다. 바이트코드는 `bc_gen.pushRelease`와 같다(`release` · 인자 `mov` · `call`, 호출 지점의 포인터 배치). pad 안의
  `drop`은 `.keep`이다.
- 그 밖에 다음 식을 내린다.
  - `retain`(식): 값을 place에 만든 뒤 `retain` 문을 둔다.
  - `string`(`str` 리터럴, 0 끝 포인터), `lift`(`new` + `store`), `undef`(코드 없음), 같은 크기 값의 `bitcast`.
  - `&x.f`: 투영이 있는 place의 `borrow`다. `mir_bc.genAddressOf`가 레지스터 정렬이면 `addr` 하나를, 아니면 `add_i16`을
    낸다.
- `str` 내장 함수(`dtor_str` · `cmp_str` · `copy_str`, `bc_gen.genCallIntrinsic`)는 프레임도 스크립트 코드도 없어서
  terminator가 아니라 문장 `intrinsic`이다. 결과를 버리는 `copy_str`은 내리지 않는다(트리 경로와 같음).
- `-v` 진단에 타입 이름을 붙였다(`return type str`, `call result Option[int]`).
- 시험은 `functions/call_managed_values.cy`다.

확인(Debug, `-Dmir` 인라인 켬)

- 예제 셋 `fmt` · `port_scanner` · `collatz`에서 트리 경로에 남는 미지원 사유 가운데 반환 타입 `^T` 147 · `str` 119 ·
  `Slice` 102, 매개변수 `str` 45, `str` 내장 97이 0이 됐다. 남은 것은 인라인할 호출 707, 반환 타입 `Result` 94 · 옵션 43
  · 벡터 34, `init` 77(옵션 · choice), `lift` 70, 옵션 지역 변수 51, `bitcast` 27이다.
- 예제의 정규화 바이트코드(트리 경로 대비): `fmt` 28,295 → 28,126, `collatz` 8,044 → 7,943, `word_count` 11,718 →
  11,595. 늘어난 함수의 원인은 호출 인자와 결과의 `mov`다(아래 "남은 것" 2). 문자열 인자는 `mov_3`이 되어 함수마다 +1 ~
  +2다.

Fable 리뷰(2026-12-14, 네 번째 조각)를 반영한 것

- 시험 1,213개와 무작위 프로그램 약 900개(관리 값, 스크립트 `@deinit`, fiber 취소 섞음)를 두 경로로 비교했다. MIR 쪽의
  정합성 차이는 없었다. 트리 경로에도 있는 fiber 취소 버그 셋은 등록부 N-65 · N-66 · N-67에 있다.
- 프레임 한도 회귀: 트리 경로에서 컴파일되는 함수가 MIR에서 'The function's locals and temporaries are too large'로
  거부되었다. 둘을 고쳤다.
  - `lift(init)`는 구조체 임시 값을 거치지 않고 상자에 바로 만든다(`aggregate.box`, `mir_bc.genInitBox`). 필드를 먼저
    계산한 뒤 `new`를 하므로 필드 계산 중에 취소되어도 상자가 새지 않는다(트리 경로는 N-67).
  - scratch와 호출 프레임이 늘 모든 지역 변수 위(`top`)에서 시작했다. 이제 그 지점에서 저장소가 살아 있을 수 있는 지역
    변수 위(`mir_bc.liveTop`)에서 시작한다. 끝난 지역 변수의 레지스터는 덮어써도 된다. 트리 경로가 끝난 임시 값을 다시
    쓰는 것과 같다. `-Dno-inline` 예제의 프레임 합은 `fmt` 19,164 → 16,412, `collatz` 5,952 → 5,817이다.
- 결과를 버리는 `cmp_str`은 내리지 않는다. `intrinsic`의 결과는 늘 지역 변수다. 투영이 있는 place는 `lowerInto`가 임시
  값으로 돌린다.

다섯 번째 조각(2026-12-14): 옵션 · choice · `Result`

- 덮는 타입에 옵션 · choice · `Result`를 더했다(비트로 옮김). `?^T`처럼 none이 0인 옵션은 레지스터 하나이고, 그 `none`은
  상수다.
- `init`(태그 + `init_case`, `none`은 페이로드가 `voidv`)은 `aggregate.init_case`가 된다. 필드는
  `bc_gen.gen_init_to`처럼 태그(타입의 첫 필드)와 오프셋 8의 페이로드(경우의 타입)다.
- 페이로드 읽기는 `field` 1번 + `case`로 온다. 그 필드의 타입은 읽는 경우의 타입이고, `case`는 그 필드 place
  그대로다(`bc_gen.gen_case`). `variant` 투영은 바이트코드가 같아서 아직 쓰지 않는다.
- `.?`: none이 0인 옵션은 `cast.unwrap_nz`(같은 비트, none이면 panic)가 되고, 다른 것은 새 rvalue `unwrap_addr`(태그를
  검사한 페이로드 주소, `bc_gen.genUnwrapAddr`)가 된다. `?^T` 지역 변수의 끝은 `drop?`(`release_opt`)다.
- `lowerInto`: 트리 IR이 같은 비트의 다른 타입 값을 place에 줄 때(`n := @copy(&opt)`, `?^T` → `^T`)는 임시 값을 거쳐
  `bitcast`한다. 레지스터 수가 다르면 트리 경로로 간다.
- 시험은 `functions/call_union_values.cy`다.

확인(Debug): `-Dmir -Dno-inline`에서 예제 셋 `fmt` · `port_scanner` · `collatz`의 함수 약 1,900개 중 트리 경로에 남는
것은 약 330개다. 미지원 사유는 벡터 지역 변수 · 반환 87, `binary_op` 36, `extern` 호출 26, 함수 포인터 24, `init` 17,
`deref` 17, `call` 16이다.

Fable 리뷰(2026-12-14, 다섯 번째 조각과 `liveTop`)를 반영한 것

- 실행 결과가 다른 경우는 없었다. 무작위 프로그램 475개를 돌렸고, `liveTop`에 "쓰는 지역은 그 지점에 살아 있다"는 단언을
  넣고 1,670개를 컴파일했다.
- 프레임 한도 회귀가 한 경우 남았다. `lowerArgs`는 평가 순서를 지키려고 앞의 place 피연산자를 통째로 임시 값에 복사한다.
  그래서 큰 구조체 인자 셋 뒤에 호출 인자가 오면(`f(b, c, d, one())`) 프레임이 65535를 넘었다. 트리 경로는 인자 칸에
  바로 복사한다. 64레지스터가 넘는 복사가 필요한 함수는 트리 경로에 남긴다(`max_ordered_copy_regs`). 예제 셋에서 걸리는
  함수는 없다. 칸에 바로 복사하는 것은 아래 "남은 것" 1에서 다룬다.

여섯 번째 조각(2026-12-14): 벡터, enum, 포인터 비교, `-> never`

- 벡터(`[N]T`)를 덮는 타입에 더했다. `init`은 원소를 `elem_size * i` 오프셋의 필드로 쓰고(`bc_gen.gen_init_to`의
  `.vector`), 남는 뒤쪽은 빈틈과 함께 0으로 채운다. `store`의 오프셋이 16비트라 65535바이트를 넘는 벡터는 트리 경로로
  간다. 원소 읽기와 쓰기는 이미 `@index_addr` 호출과 `p.*`로 덮였다. `mir_bc.initFields`는 필드 목록을 `Gen`의 버퍼에
  만든다.
- enum은 스칼라(8바이트)다. `==` · `!=`는 `bc_emit.pushCmp`가 받는 타입까지 덮는다. enum과 포인터이고, `^T`는 같은
  객체인지를 본다.
- `-> never` 함수(끝이 `trap`이나 돌아오지 않는 호출)를 덮는다.
- `-v` 진단에 `binary_op`의 연산자와 타입을 붙였다(`equal_equal Ptr`).
- 시험은 `functions/call_vector_values.cy`이고, `call_union_values.cy`에 enum과 포인터 비교를 더했다.

확인(Debug, `-Dmir -Dno-inline`): 예제 셋에서 트리 경로에 남는 것은 약 150개다. 미지원 사유는 `extern` 호출 32, `deref`
17, 함수 포인터 24, `discard` 11, 함수 값 6, `await` · `fiber_resume` 12다.

측정(2026-12-14, `da798426`, M1 Max, ReleaseSafe, 같은 세션에서 트리 → MIR → 트리 순)

| 항목 | 트리 | `-Dmir` | 트리(다시) |
| --- | --- | --- | --- |
| `print(1)` | 7.24 ms | 7.12 | 6.96 |
| `use os` + `print(1)` | 9.34 | 9.32 | 8.96 |
| `cyber compile` port_scanner | 24.01 | 24.49 | 23.28 |
| `cyber compile` fmt | 22.73 | 23.38 | 22.05 |
| fib · for · string · heap · alloc · fiber 본문 | 20.68 · 27.06 · 53.50 · 19.79 · 531.2 · 19.23 | 20.59 · 27.19 · 53.52 · 19.78 · 529.9 · 19.22 | |

- 본문 시간은 ±1% 안이고, 시작 비용은 차이가 없다. `cyber compile`은 +2 ~ +6%로 예산(5%) 언저리다.
- 인라인을 끈 두 빌드끼리는 fmt가 21.3 → 26.4 ms(+24%)다. 인라인을 켠 빌드에서는 인라인할 호출이 있는 함수가 트리 경로에
  남아 MIR의 비용이 덜 보인다. 계측하면(fmt, `-Dno-inline`) 함수 생성 전체가 트리는 2.6 ms, MIR은 약 7 ms다(내리기 1.5,
  레지스터 배정 2.0, 나머지 생성 3.4). 2단계에서 인라인이 MIR로 오면 이 비용이 그대로 드러난다.
- 바로 고친 것은 셋이다(26.4 → 24.9 ms).
  - 탐욕 배정의 안정 정렬(`std.mem.sort`, 블록 정렬의 `memset`)을 불안정 정렬로 바꿨다.
  - `liveTop`은 scratch를 처음 잡을 때만 구한다.
  - 호출 지점 포인터 배치는 마지막 표시의 뒤를 잘라 해시 키를 짧게 했다.
- 남은 비용(프로파일, MIR 경로 616 샘플 중): 레지스터 배정 154(블록 순서, 비트셋 할당 · 합집합), 내리기 176(문장 · 블록
  배열 추가, cancel pad 다시 내리기), 호출 지점 포인터 배치 해시(`get_uniq_ptr_layout`) 99, 블록 배치 27.
- 남은 비용은 1단계 완료 기준(컴파일 시간 예산)을 넘으므로 기본으로 켜기 전에 줄여야 한다. 방법은 다음과 같다.
  - 비트셋을 함수 하나의 arena 한 덩어리로 둔다.
  - 간섭 그래프 대신 블록 순서 위에서 구간으로 배정한다(선형 주사).
  - 지점 배치가 직전 지점과 같으면 다시 해시하지 않는다.
  - MIR 몸체의 arena를 함수 사이에 재사용한다.
- 시도해서 효과가 없던 것: 몸체와 생성기의 함수별 메모리를 Compiler의 arena 하나에 모으고 함수마다
  `reset(.retain_capacity)`했다(24.9 → 24.9 ms). 할당자가 mimalloc이라 할당은 병목이 아니다. 남은 비용은 패스 수(내리기,
  저장소 고정점, 간섭, 블록 순서 두 번, 생성)에서 온다. 그러니 패스를 합치거나 간섭 그래프를 없애는 쪽이어야 한다.

컴파일 시간 줄이기(2026-12-15)

- 레지스터 배정을 간섭 그래프와 탐욕 색칠에서 배치 순서 위의 선형 주사로 바꿨다.
  - 지역 변수마다 살아 있을 수 있는 첫 지점과 마지막 지점으로 구간을 만든다. 지점은 블록 시작의 may-live 집합,
    `storage_live` · `storage_dead`, 블록 끝에서 얻는다. 시작 순으로, 겹치는 구간이 쓰지 않는 가장 낮은 레지스터를 준다.
  - 배치 끝의 cancel pad까지 구간을 늘리면 프레임 합이 8% 커진다. 그래서 pad에서 살아 있는 본체 지역 변수는 본체 구간만
    쓴다. pad로 가는 호출 지점마다 살아 있기 때문이다. pad에서 생긴 지역 변수만 그 지역 변수들을 피한다(`pinned`). 예제
    67개의 프레임 합은 47,372 → 47,364다.
  - trace 빌드는 지점마다 살아 있을 수 있는 지역 변수들의 레지스터가 겹치지 않는지 단언한다. pad에서는 둘 다 본체 지역
    변수인 쌍을 뺀다. 한 pad를 쓰는 호출 지점들은 서로 다른 임시 값을 둘 수 있고, pad는 모든 지점에서 살아 있는 것만
    쓰기 때문이다.
- 데이터 흐름도 배치 순서로 돌려 블록 순서 계산을 한 번 줄였고, 비트셋은 한 덩어리로 할당한다. 지역 변수의 크기와 스택
  포인터 여부(`may_hold_stack_ptr`)는 지역 변수마다 한 번만 구한다. 그래서 호출 지점 포인터 배치는 포인터 없는 지역
  변수를 건너뛴다.
- ReleaseSafe에서 `Allocator.alloc` · `free`는 메모리를 무늬로 채운다(내리기 비용의 23%가 `memset`). 블록, 지역 변수,
  문장 배열을 첫 용량 16 · 32 · 8에서 두 배씩 키운다.
- 결과(인라인 끈 빌드끼리, 트리 대비): fmt는 21.4 → 24.9 ms(+16.5%)이던 것이 24.2 ms(+13.0%)가 되었고, port_scanner는
  +20.9% → +17.9%다. 바이트코드 명령 수는 같다. 남은 MIR 비용(프로파일, fmt 500회)은 내리기 약 765, 블록 생성 · 호출 약
  500이고, 배정은 줄어든 뒤의 값을 확인해야 한다.
- 함수 사이 재사용(같은 날, 두 번째): 함수 698개(fmt)의 몸체는 평균 블록 10 · 지역 변수 11 · 문장 28개라 함수마다의 고정
  비용이 컸다. 내리기의 39%가 `mem.Allocator`였다. ReleaseSafe의 `alloc` · `free` · `clearRetainingCapacity`는 메모리를
  무늬로 채운다.
  - `Compiler.mir_cache`(`mir_bc.Cache`)에 담긴 것을 다음 함수가 다시 쓴다. body, Lowerer 목록(`mir_lower.Lists`),
    생성기 배열, 블록 순서 임시 메모리(`mir.OrderScratch`)다. body는 블록과 지역 변수 목록이고, 블록마다의 문장 목록은
    `reset`이 `spare`로 돌려 다음 블록이 쓴다. `genAll` 끝에 푼다. 비우기는 `items.len = 0`이다.
  - 배정에서 구간 정렬을 없앴다. 지점을 차례로 지나며 처음 닿은 순서가 곧 시작 순서다. 블록 시작에서는 지역 변수 번호
    순이고, trace 빌드가 이를 단언한다. 고정점은 배치 순서상 뒤로 가는 간선의 집합이 바뀔 때만 한 라운드를 더 돈다.
    앞으로 가는 변화는 같은 라운드에서 받는다.
  - `p.*`의 투영은 정적 slice다.
  - 결과(인라인 끈 ReleaseSafe 빌드끼리, 트리 대비): `cyber compile`은 fmt +15.3% → +10.9%(21.2 → 23.5 ms), 실행(덤프
    없음)은 fmt +14.1% → +11.5%(18.8 → 20.8 ms)다. 예제 67개의 정규화 바이트코드는 같다. 배정은 660 → 418 샘플이다.
  - 남은 MIR 고유 비용(프로파일, fmt 500회)은 셋이다. 내리기가 약 530(고르게 퍼짐), 배정이 약 420(데이터 흐름 · 구간 약
    270, 블록 순서 72), 호출 지점 포인터 배치를 지점마다 처음부터 만드는 `setSiteLayout`이 약 150이다. 생성 자체는 트리
    경로와 비슷하다. MIR은 `mov`를 약 2,700개 더 낸다(fmt 명령 23,438 → 25,203, 호출 인자 · 결과의 임시 값 경유, 아래
    "남은 것" 2).
  - 할당 줄이기는 한계에 왔고, 5%에 닿으려면 패스를 줄여야 한다. 방법은 셋이다. 첫째, 내리기가 지역 변수의 구간을 바로
    낸다(구조화된 트리 IR이라 대부분 고정점이 필요 없음). 둘째, 지점 배치를 직전 지점과의 차이로 만든다. 셋째, 인자 칸을
    합친다.
  - 시도해서 효과가 없던 것: 호출 지점 포인터 배치를 직전 지점과의 차이로 고쳤다. 끝난 지역 변수는 지우고 새로 산 지역
    변수만 표시하는 것이다. trace 빌드에서 처음부터 만든 배치와 대조하면 모두 맞았지만 fmt 실행 시간이 같았다(22.1 →
    22.1 ms). 호출 사이에 바뀌는 것이 대부분 인자 하나를 담는 짧은 임시 값이라 다시 표시할 양이 줄지 않는다. 그래서
    되돌렸다. Fable 리뷰(무작위 프로그램 61개, 코퍼스 일부)에서 버그는 없었다. 리뷰의 권고대로 trace 빌드가 `order_at`의
    빈칸을 읽지 않는지 단언한다.

- 세 번째(2026-12-15): 고정점의 라운드가 구간도 만든다. 뒤로 가는 간선이 바뀌면 그 라운드의 구간을 버리고 다시 만든다.
  구조화된 내리기는 루프 몸체의 지역 변수를 뒤로 가는 간선 전에 끝내므로 거의 늘 한 라운드다. pad 찾기는 side code
  블록에서만 한다. 바이트코드는 같고, fmt `cyber compile`(인라인 끈 빌드끼리)은 +11.0% → +10.4%다. 인라인 켠 기본
  빌드끼리는 22.2 → 22.8 ms(+2.8%)로 예산 안이다. 포인터가 없는 함수의 지점 배치 건너뛰기는 효과가 없었다. 거의 모든
  함수에 `&Self` 같은 스택 포인터가 있기 때문이다.

일곱 번째 조각(2026-12-15): 함수 값

- 덮는 타입에 함수 포인터(`fn(...)`, `func_ptr`)와 함수 union(`Func[...]`, 계수됨)을 더했다. `release` · `retain`은
  `^T`와 함수 union(`mir_lower.isCounted`)을 같게 다룬다. `release`는 객체 포인터 하나를 다루는 같은 명령이다.
- 호출: `call_ptr`는 `Callee.ptr`로, `call_union`은 `func_union`으로 내린다. extern 시그니처의 `call_ptr`는 디스패치
  함수를 거쳐야 해서 트리 경로에 남긴다. callee는 인자보다 먼저 평가된다. `lowerArgs`에 맨 앞 피연산자로 넣어 같은 평가
  순서 규칙을 받게 한다. 바이트코드는 반환 칸, 호출 정보 3칸, 함수 값을 담는 callee 칸, 인자의 순서로
  놓는다(`emit.beginCall`의 `hasCalleeValue`). 결과를 쓰면 `chk_err_set`의 동적 검사를
  낸다(`emit.push_chk_err_set_dyn_reg`).
- 값 만들기: `func_ptr`(`emit.gen_funcptr2`)와, 함수 포인터를 union으로 싸는 `func`(`fn_union`)를 덮는다. 람다(클로저)는
  아직 트리 경로다.
- 시험은 `functions/call_func_values.cy`다.
- 예제 셋 `fmt` · `port_scanner` · `collatz`(`-Dmir -Dno-inline`)에서 트리 경로에 남는 것은 약 150 → 115다. 미지원
  사유는 `extern` 호출 32, `deref` 17, `discard` 13, 람다 6, `await` · `fiber_resume` 12다.
- Fable 리뷰(차등 시험 8개, `src/test` 약 1,500개를 두 경로로): MIR만의 버그는 없다. 두 경로 공통의 기존 버그 하나를
  등록부 N-76에 올렸다. callee인 `Func` 지역 변수를 인자가 바꾸면 use-after-free가 난다. 권고대로 검증기가 `.ptr` ·
  `.func_union` 호출의 결과 자리 타입을 callee 시그니처의 반환 타입과 대조한다. 결과를 쓰는 호출은 반환 칸에서 `mov`로
  옮기느라 프레임이 늘어난다(+2). 이것은 아래 "남은 것" 2에서 다룬다.

여덟 번째 조각(2026-12-15): 재해석 읽기, 주소의 `bitcast`, 버리는 `!void`

- 원시 포인터를 다른 타입으로 읽는 `deref`(`@copy` · `@destruct` · `@eq`가 `as[Ptr] p`를 `Raw`로 읽음)에는, `p.*` 뒤에
  읽는 타입의 오프셋 0 필드 투영을 붙인다. `mir_bc.locate`가 이것을 포인터 + 오프셋 읽기로 낸다(`bc_gen.gen_deref`는
  읽는 타입으로 `load`).
- `&(as[T] x)`는 `x`의 주소다(`bc_gen.genAddressOf2`의 `bitcast` 분기).
- 크기 0인 필드나 `case`를 버리는 문장은 접힌 레코드의 뿌리만 평가한다(`gen_field`의 `fold_rec_offset`). `!void`를 풀고
  버리는 `step(n)!`이 그런 문장이다. `-v` 진단은 버리는 식의 종류와 타입을 붙이고, `deref`에는 포인터 타입을 붙인다.
- 예제 셋에서 트리 경로에 남는 것은 약 115 → 90이다. 미지원 사유는 `extern` 호출 32, 람다 6, `await` · `fiber_resume`
  12, 전역 변수 6과 그 밖의 작은 것들이다.

아홉 번째 조각(2026-12-15): `extern` 호출과 extern 함수 포인터

- `extern` 함수(`.extern_` · `.vm_extern_variant`) 호출은 사용자 함수 호출과 같은 `call` terminator다. 바이트코드는 트리
  경로처럼 `emit.pushCall`(재배치를 단 `call_host`)이고 오류 집합 검사는 없다. 그 검사는 `hostFunc`에만 있다.
- extern 함수 포인터 호출은 새 callee `extern_ptr`다. 디스패치 함수(`emit.ensureExternFuncPtrDispatch`)가 포인터를 첫
  인자로 받으므로 `base + 4`에 포인터를, 그 뒤에 인자를 둔다(`bc_gen.genCallExternPtr`). 트리 경로와 달리 지점의 포인터
  배치를 남긴다. 직접 extern 호출과 같게 한 것이다. 검증기는 결과 자리 타입을 함수 포인터 시그니처의 반환 타입과
  대조한다.
- `cyber -v`의 실행 추적이 디스패치 `call_host`에서 panic하던 것을 고쳤다. `bytecode.write_inst`가 선언된 호스트 함수만
  찾았기 때문이다. 두 경로 공통이고, 추적 출력만의 결함이다.
- Fable 리뷰: MIR만의 버그는 없다. 두 경로 공통의 기존 결함 둘을 등록했다. N-77은 extern 콜백 안에서 VM 스택이 성장하면
  crash하는 것이고, N-78은 본문 있는 `#[extern]` 함수를 직접 호출하면 메시지 없는 EvalError가 나는 것이다. extern 포인터
  호출의 지점 포인터 배치는 N-77 때문에 실행으로 확인하지 못했다.
- 시험은 `ffi/ffi.cy` 끝의 `call_externs`(직접 · 포인터 · 콜백 인자 · void 호출)와 `ffi/variadic.cy` 끝의
  `fmt_pair`(가변 인자 변형)다.
- 예제 셋에서 트리 경로에 남는 것은 83 → 52다. 미지원 사유는 람다 6, `await` · `fiber_resume` 12, 전역 변수 6, `field`
  5, `init` 4, `declare_local void` 4, `call result void` 4 등이다.

열 번째 조각(2026-12-15): 전역 변수

- 전역 변수의 읽기(`global`), 쓰기(`set_global`), 필드(`H.x`, `H.y = v`), `&G`를 덮는다. `global_addr` rvalue를
  `Ptr[void]` 임시 값에 넣고, 그 pointee를 오프셋 0의 필드(전역 변수의 값 타입)로 읽고 쓴다(`mir_lower.globalPlace`).
  트리 경로처럼 주소를 먼저, 값을 나중에 계산한다.
- 주소 명령은 `bc_emit.pushGlobalAddr`로 옮겨 두 경로가 함께 쓴다(`nops` 꼬리표는 `pushNopLabel`). 관리 값 전역 변수에는
  spawn 스레드에서 panic하는 `global_addr`를, 그 밖에는 재배치를 단 `const_64`를 낸다.
- 평가 순서: 지역 변수와 그 필드는 쓰는 자리에서 읽는다. 트리 경로도 레지스터를 그 자리에서 읽고, 포인터를 받는 호출
  둘레는 sema가 `_seq` 지역 변수로 순서 짓는다. 전역 변수는 sema가 순서 짓지 않는다. 처음 판은 `H.x + bump()`의 `H.x`를
  `bump` 뒤에 읽어 트리 경로와 결과가 달랐다(102 대 202).
- Fable 리뷰(같은 날)를 반영한 것
  - 이항 연산과 비교에서, 왼쪽이 포인터를 거친 자리이고 오른쪽이 단순 피연산자가 아니면 왼쪽을 먼저 임시 값에
    읽는다(`lowerLeft`, `lowerArgs`와 같은 규칙). 전역 변수도 주소를 거치므로 여기에 든다. 고치기 전에는
    `p.x + chg()`(`chg`가 별칭으로 pointee를 바꿈)와 `NB.?.v + setbox()`(옛 객체가 해제됨)의 왼쪽이 호출 뒤에 읽혔다.
    앞의 것은 이 조각 전부터 있던 MIR 버그다.
  - 피연산자마다 바로 읽게 했더니 fmt 명령이 +229개였다. 인자 칸에 바로 읽던 것이 임시 값을 거쳤기 때문이다. 그래서 이항
    연산과 비교로 좁혔고, 예제 셋의 명령 수는 이 조각 전과 같다.
  - 받는 쪽 포인터: 지역 변수에서 필드나 `p.*`로 닿는 포인터만 저장할 때 읽는다. 전역 변수에서 닿는
    포인터(`HH.p.x = swap_p()`)는 먼저 읽는다(`isPlacePath`, 트리 경로 `bc_gen.isPlacePath`와 같음). 처음 판은 이것도
    저장할 때 읽었다.
  - 같은 날 트리 경로도 고쳤다(`9fff680f`). 메모리에 있는 받는 쪽 포인터(wasm32의 4바이트 포인터 필드)를 먼저 읽어
    `functions/call_struct_places.cy`가 wasm에서만 실패했다. 규칙은 `project_eval_order.md` "받는 쪽 포인터"에 있다.
  - 두 경로 공통의 기존 문제는 등록부 N-79(`^T` 전역 변수를 바꾸는 우변의 use-after-free), N-80(`str` 전역 변수 `+`의
    왼쪽 읽기 순서)이다. 트리 경로만의 cancel 누수(`^D{id=susp()}`)는 N-67이다.
- 시험은 `functions/call_globals.cy`다. 호출 둘레의 읽기 순서, 필드, 구조체 대입, `str` · `?^T` 전역 변수, `&G`, 전역
  포인터를 본다.
- `src/test`와 예제 전체(`-Dmir -Dno-inline`)에서 `global` · `set_global` 미지원 사유로 남던 함수 147개(고유 이름
  기준)가 모두 MIR로 내려간다.

열한 번째 조각(2026-12-15): `void` 값

- `void` 지역 변수와 매개변수를 받는다. 이것은 레지스터가 없는 MIR 지역 변수다. 크기가 0이고, 트리 경로
  `bc_gen.gen_void`처럼 칸이 없다.
- `void` 자리에 주는 값은 대입 없이 평가만 한다(`mir_lower.lowerVoid`). `set_ret`(`void` 함수의 `return tick()`),
  `declare_local` · `set_local`이 이 길로 간다.
  - 지역 변수 · `voidv` · `undef`는 코드가 없다.
  - 호출은 결과 자리 없이 한다. 돌아오지 않는 호출도 `void` 자리에 줄 수 있다(`!void`의 `r !else panic(..)`).
  - `Ptr[void]`의 `p.*`는 포인터만 평가한다.
  - 크기 0인 필드와 `case`는 레코드의 뿌리만 평가한다.
- `void` 인자(`keep(tick())`처럼 `void`로 인스턴스된 제네릭)는 비트 없는 `void` 상수 피연산자이고 `mir_bc.genCall`이
  칸을 만들지 않는다. `?void` · `!void`의 `init`은 페이로드를 평가만 하고 태그만 쓴다(`lowerInitCase`).
- 이로써 모든 파일에 인스턴스되는 core의 `@send[void]` · `@send_bytes[void]` · `Future[void].@receive`가 MIR로 내려간다.
- 시험은 `functions/call_void_values.cy`다.
- Fable 리뷰: MIR만의 버그는 없다.
  - 반영한 것은 둘이다. `?void` · `!void` `init`의 태그는 상수만 받는다(페이로드를 먼저 평가하므로). `void` 필드가 있는
    구조체 `init`에 남던 죽은 `const_16`을 고쳤다(`mir_bc.genInit`).
  - 두 경로 공통의 기존 버그 둘을 등록했다. N-81은 `void` 호출 인자가 `_seq`로 끌어올린 뒤 인자보다 늦게 실행되는 것과
    cancel 누수이고, N-82는 `void` 전역 변수의 컴파일러 panic이다.
- `src/test`와 예제 전체(`-Dmir -Dno-inline`)에서 트리 경로에 남는 고유 (함수, 미지원 사유) 쌍은 390 → 282다. `void`
  미지원 사유(`declare_local void`, `call result void`, `void Ptr`, `?void`의 `init`, `parameter type void`)는 없어졌다.
  `void` 값을 `p.*` · 필드 · 전역 변수에 대입하는 문장(`set_deref` · `set_field` · `set_global`)은 아직 트리 경로다.
  예제 셋에서 트리 경로에 남는 함수는 46 → 31이다.

- 같은 날: `==` · `!=`가 받는 타입을 `bc_emit.pushCmp`에 맞췄다(`error`, 오류 집합 값, `symbol`, 함수 포인터).
  `test.eq[error]` 같은 인스턴스와 `fs`의 오류 비교(`write_all_span` · `remove_tree` · `create_dir_all`)가 MIR로
  내려간다. 시험은 `functions/call_union_values.cy` 끝에 있다. Fable 리뷰에서 버그는 없었다. 오류 집합은 늘 64비트
  `raw`이고, `pushCmp`의 제자리 zero-extend는 트리 경로와 같으며, 묶인 필드는 scratch로 읽는다.

열두 번째 조각(2026-12-16): 람다

- 람다 몸체(`userLambda`, generator 제외)를 내린다. 몸체 종류는 `.lambda`다. 지역 변수를 캡처한 람다는 매개변수 바로
  뒤에 클로저 지역 변수(`LocalKind.closure`, 타입은 포인터의 비트인 `r64`)를 둔다. 바이트코드에서는 프레임의 callee
  칸(`cur_proc.closure_local`)이다. `Body.firstFree()`는 반환값, 매개변수, 클로저 뒤의 첫 지역 변수다. 그래서 레지스터
  배정과 trace 검사가 이 셋을 건너뛴다.
- 캡처한 값(`captured`)은 클로저 지역 변수의 첫 투영 `capN`이다. `mir_bc.locate`가 `captured` 명령으로 scratch
  레지스터에 읽고, 그 뒤의 `deref`와 필드는 포인터를 거친 자리로 다룬다.
  - 캡처한 값은 `^T`나 borrow이고 람다 안에서 바뀌지 않는다(`setCaptured`는 트리 경로도 생성하지 못함). 그래서 평가 순서
    규칙에서 지역 변수처럼 다룬다(`isPlacePath`, `isPlainOperand`, `readsPlace`).
  - 검증기는 `capN`이 클로저의 첫 투영인지, 캡처한 값 자체에 쓰지 않는지 본다(`writes_captured`). 포인터를 거친 쓰기는
    된다.
- 람다 값(`lambda` 식): 캡처가 없으면 `func_ptr`, 있으면 `closure` rvalue다(`bc_gen.gen_lambda`). 사본 캡처(`^copy(x)`의
  `lift`)는 먼저 임시 값에 만들어 `move`로 넘기고, 지역 변수 자체의 캡처(`^T` · borrow)는 `copy`로 넘긴다.
  `mir_bc.genClosure`는 `move` 피연산자에 `Heap.owned_capture_bit`를 단다. 클로저가 그 참조를 넘겨받는다는 뜻이다.
  `pinned`는 rvalue에 둔다.
- 시험은 `functions/call_closure_values.cy`다. 캡처 없는 람다, `^T` · 사본 · borrow 캡처, 캡처한 값을 인자로 주기,
  캡처한 `^T` 구조체의 필드 읽기와 쓰기, 루프와 람다 안의 클로저를 본다.
- `src/test`와 예제 전체(`-Dmir -Dno-inline`)에서 람다 미지원 사유(206)가 없어졌고, 트리 경로에 남는 고유 (함수, 미지원
  사유) 줄은 282 → 219다.
- 생성 코드(인라인 켬, 트리 경로 대비): 예제 셋 fmt 28,265 → 27,638 · port_scanner 31,979 → 31,787 · collatz 8,038 →
  7,937. 함수 union 호출(`call_union`)이 있는 람다 몸체는 명령이 1 ~ 3개 늘어난다. 인자와 결과를 임시 값을 거쳐 옮기는,
  아래 "남은 것" 2의 `mov`다.
- Fable 리뷰: MIR만의 버그는 없다. 트리 경로는 사본이 아닌 캡처의 레지스터를 검사하지 않아, 0x8000 이상이면
  `owned_capture_bit`로 읽혀 segfault였다. 이제 두 경로가 `emit.checkCaptureReg`로 같은 컴파일 오류를 낸다(시험
  `functions/closure_capture_reg_high_error.cy`). 두 경로 공통의 기존 버그 N-83 ~ N-85를 등록했다. 차례로 pinned
  클로저가 가진 함수 포인터 사본의 상자 누수, 람다 안에서 캡처한 `^T`의 필드를 `&&`로 빌리지 못하는 것, 캡처한 `^T`
  변수의 주소나 대입이 내부 문구로 거부되는 것이다. `setCaptured`를 MIR에 넣을 때는 캡처 값을 지역 변수처럼 다루는 평가
  순서 판정을 다시 본다.

열세 번째 조각(2026-12-16): trait 객체와 trait 호출

- trait 객체 타입 `&Dyn[T]`(`borrow_trait`) · `^Dyn[T]`(`ref_trait`)을 값으로 받는다(`isValue`). 16바이트, 레지스터
  둘(vtable, 수신자)이고 비트로 옮긴다. `^Dyn[T]`의 정리는 트리 IR이 `@destruct` 호출로 밝혀 둔다(`sema_local`).
- `trait` 식은 `trait_obj` rvalue가 된다(`bc_gen.gen_trait`의 `trait` 명령, vtable 번호는 `gen_vtables`).
- `call_trait`는 `call` terminator의 callee `trait`(`recv`, `vtable_idx`, `ret`)가 된다. 반환 타입은 callee에서 알 수
  없으므로 따로 callee에 적어 둔다.
  - 내리기는 함수 값 호출과 같은 `lowerCallValue`가 한다. trait 객체를 먼저, 수신자 뒤의 인자를 나중에
    평가한다(`args[1..]`, 수신자는 trait 객체에 있음).
  - 바이트코드는 trait 객체를 callee 칸과 첫 인자 칸(`base + 3`, `base + 4`)에, 인자를 `base + 5`부터 두고
    `call_trait base, idx`를 낸다. 결과가 있으면 `push_chk_err_set_dyn_reg`를 낸다(트리 경로와 같음).
  - 검증기는 `recv`가 trait 객체 타입인지, 결과 자리가 `ret`인지 본다.
- 시험은 `functions/call_trait_values.cy`다. `&Dyn` · `^Dyn`, 매개변수 · 결과 · 필드 · 리스트의 trait 객체, 구조체 ·
  `str` · `!int` 결과, 기본 메서드, trait 객체와 인자의 평가 순서를 본다.
- `src/test`와 예제 전체(`-Dmir -Dno-inline`)에서 `declare_local Borrow`(trait 기본 메서드의 `self` 등) 미지원 사유가
  없어졌다. 예제 `calculator`의 `Calculator :: @init`은 이제 `^Add{}`(크기 0 구조체의 `lift`)에서 멈춘다.
- 생성 코드(인라인 켬): trait 함수에서 늘어난 명령은 아래 "남은 것" 2의 `mov`(인자와 결과를 임시 값으로 옮김)뿐이다.
  예제 셋 fmt는 27,638 그대로다.
- 같은 날 두 경로 공통의 기존 결함 N-86을 고쳤다. 프레임 포인터 배치가 `&Dyn[T]`의 수신자(두 번째 레지스터)를 표시하지
  않아, 스택이 옮겨진 뒤 수신자가 해제된 스택을 가리켰다. 이제 `bc_emit.mark_stack_ptr_bytes`가 `borrow_trait`를
  표시한다. MIR 호출 지점은 callee 칸의 trait 객체도 표시한다(`setSiteLayout`의 `trait_obj`, 트리 경로는 `reserve_reg`가
  표시). 시험은 `functions/trait_borrow_stack_grow.cy`다.
- Fable 리뷰: 이 조각이 넣은 MIR 버그는 없다.
  - 앞 조각부터 있던 MIR만의 결함 하나를 고쳤다. 호출 지점이 반환 칸을 포인터 배치에 표시하지 않았다. 그래서 callee가
    borrow(`-> scope &int`, `&Dyn[T]`)를 쓴 뒤 그 프레임의 소멸자가 스택을 옮기면 낡은 값을 읽었다. 이제
    `mir_bc.markSiteSlot`이 표시한다(트리 경로는 `reserve_reg`가 표시). 시험은
    `functions/call_return_borrow_stack_grow.cy`다.
  - 두 경로 공통의 기존 결함 N-87을 등록했다. trait 호출의 인자가 수신자를 쥔 자리를 바꾸면 해제된 객체로 호출한다.
  - 스택이 옮겨진 뒤의 `&Dyn[T]`는 필드 · `?&Dyn` · `!&Dyn` · choice · `[2]&Dyn` · fiber 스택 · 클로저 캡처 · cancel
    pad에서 두 경로 모두 통과했다.

열네 번째 조각(2026-12-16): `cunion`, choice 태그, 크기 0 구조체의 `lift`

- 필드 읽기(`lowerPlace`의 `field`)가 선언 타입과 읽는 타입이 다른 두 경우를 받는다. 트리 경로처럼 읽는 타입으로
  읽는다(`bc_gen.gen_field`). 이 미지원 사유(`field`, core의 `@destruct` · `@copy` · `@eq`)로 남던 함수가 MIR로
  내려간다.
  - choice의 태그는 `int`로 선언되고 enum `Tag`로 읽힌다(같은 크기의 스칼라).
  - `cunion`은 필드 하나를 `void`로 선언하고(`sema_type`) 모든 case를 오프셋 0에서 그 case의 타입으로 읽는다.
- `cunion` 값(`isValue`)과 그 `init`을 덮는다. `init`은 `init_case` aggregate이고 피연산자는 payload 하나다.
  `initFields`가 오프셋 0의 case를 주고 나머지는 0으로 채운다.
- `^T{}`인 크기 0 구조체(`^Add{}`): 필드는 효과만 평가하고(`lowerVoid`의 `init`), 상자에는 쓸 것이 없다(`initFields`가
  빈 목록). 예제 `calculator`의 `Calculator :: @init`이 내려간다.
- 시험은 `types/cunion_values.cy`다.
- Fable 리뷰: MIR만의 버그는 없다. 기존 결함 둘을 등록했다. 호출 결과의 `cunion` case를 인덱싱하면 트리 경로에서만 나는
  컴파일 오류(N-88)와, 두 경로 공통으로 스택 주소를 담은 `cunion` case가 스택 이동 뒤에 고쳐지지 않는 것(N-89)이다.
- 크기 0 벡터(`[0]int`, core `**`의 결과, 파일마다 26)와 크기 0 구조체 지역 변수 · 매개변수는 그대로 트리 경로다(열다섯
  번째 조각에서 넓힘).
- 같은 날: 돌아오지 않는 호출을 값 자리에 주는 대입(`x := r !else fail(..)`, `?else usage()`)을 덮었다. 자리에는 값이
  닿지 않으므로 호출만 내린다(`lowerInto`, `void` 자리와 같음). 미지원 사유 `set_local`로 남던 예제 `main`(ciphers ·
  shapes 등 29)이 내려간다. 시험은 `functions/call_never_assign.cy`다.

열다섯 번째 조각(2026-12-16): 크기 0 값과 한두 개짜리 미지원 사유

- 집계를 새로 했다(`src/test`와 예제 전체, `-Dmir -Dno-inline`, 파일마다 센 수). 트리 경로에 남는 함수는 2,790이다:
  `fiber_resume` 1,580 · `await_` 895 · `suspend_` 96 · `gen_next` 64 · `parameter type FnTuple` 54 · `gen_end void` 33
  · `return type Vector` 26 · `call of a generator` 16 · `call` 16 · `parameter type Vector` 2 ·
  `large operand before a call` 2 · `equal_equal void` 2 · `unwrap_nz` · `unwrap_addr` · `set_global` · `cmp` 1씩.
- 크기 0 값: `isVoid`가 `void`에 더해 크기 0 구조체와 벡터(인자 없는 함수의 `FnTuple`, `[0]T`, `[3]void`)를 받는다. 트리
  경로처럼 레지스터가 없고, 자리에 주는 값은 효과만 평가한다(`lowerVoid`, `init`은 크기 0 구조체 · 벡터).
  - 지역 변수, 매개변수, 결과, 호출 결과, 필드 대입(`p.e = tick()`), `p.* =`가 내려간다.
  - `FnTuple`(core `@spawn` · `@new_fiber` · `Scope.start` 등)과 core `**` · `+`의 크기 0 판이 MIR로 간다. 미지원 사유
    `call` 16도 같이 없어졌다(`s.start(f, {})`의 크기 0 인자).
- 좁은 정수 `switch`의 범위 case(`cmp`): 왼쪽은 `i8` · `r8` 등이고 오른쪽은 `int` 상수다. 트리 경로는 두 레지스터를 왼쪽
  폭으로 늘려 비교하므로(`bc_gen.genCompare`) 상수에 왼쪽 타입을 준다.
- `&n.next.?`(`?^T`의 주소, N-13): 옵션 자리를 읽어 `unwrap_nz`로 `none`을 검사한 뒤 그 자리를
  빌린다(`bc_gen.genAddressOf2`).
- `^T` 위의 `.!case`(`unwrap_addr`, `res.root.?.!root`): 상자 포인터를 읽기만 한다.
- `void`의 `==` · `!=`: 두 쪽을 평가하고 결과는 상수다(`emit.pushCmp`).
- 돌아오지 않는 호출로 전역 변수를 초기화할 때(`global foo int = panic('boom')`)는 호출만 내린다.
- 진단: 인자 타입(`argument type`)과 끝으로 빠지는 cancel pad(`cancel pad falls through`)에 따로 사유를 적는다(전에는
  `call`).
- 시험은 `functions/call_empty_values.cy`다. 남은 작은 사유는 `large operand before a call`(2단계)과 generator
  호출뿐이다.
- 기본 · `-Dmir` · `-Dmir -Dno-inline`에서 전체 시험이 통과했다(1,601).
- Fable 리뷰: MIR만의 동작 버그는 없다.
  - never 호출로 전역 변수를 초기화하는 분기가 문장 끝의 `endTemps`를 건너뛰어 임시 값이 늦게 죽던 것을 고쳤다.
  - 두 경로 공통의 기존 결함 셋을 같이 고쳤다. N-82(크기 0 전역 변수의 컴파일러 panic)와, N-93의 둘(범위 case의 음수
    시작, 좁은 정수 범위 끝값의 잘림)이다.
  - 그 고침의 리뷰가 찾은 `r64` 음수 끝값 회귀도 고쳤다(`r64`는 끝값을 `r64`로 평가).

열여섯 번째 조각(2026-12-16): main 블록

- `mir_lower.lowerMainBlock` · `mir_bc.genMainBlock`을 더했고, `bc_gen.mainBlock`이 이것을 먼저 시도한다. Body 종류는
  `main`이고, 지역 변수 0은 `void` 반환 칸이고, 매개변수는 없다. 레지스터 0은 트리 경로처럼 비워
  둔다(`emit.reserveMainRegs`, 배정의 기준이 1). 몸체 끝과 `return`은 `return_` terminator이고 main에서는 `end` 명령을
  낸다. main은 취소될 fiber가 아니라서 cancel site가 없다(`lowerCancel`이 `none`, `bc_gen.push_cancel_site`와 같다).
- REPL(`persist_main`)의 이월 지역 변수는 따로 다룰 것이 없었다. sema가 이미 IR로 풀어 둔다. 앞 eval의 값은 상수 주소의
  `deref`로 초기화하고, 최상위 지역 변수는 `@trackMainLocal(name, type, &x)`로, 결과는 `@mainResult`로 넘긴다. VM은
  `end` 뒤에 그 주소를 읽는다. 배정은 storage 구간을 기준으로 하고, 최상위 지역 변수에는 몸체 끝까지 `storage_dead`가
  없다. 그래서 다른 지역 변수가 그 레지스터를 쓰지 않는다.
- 예제 67개 중 64개의 main이 MIR로 간다. 남은 셋(`fiber` · `happy` · `next_prime`)은 generator 호출 때문이다.
- 명령 수(Debug, `-Dmir -Dno-inline`, 이 조각 전과 비교): fmt · collatz 0, port_scanner · word_count +1, 짧은 시험
  스크립트 74 → 84. 늘어난 것은 함수에서와 같은 호출 인자 · 결과의 `mov`(아래 "남은 것" 2)다.
- 기본 · `-Dmir` · `-Dmir -Dno-inline`에서 전체 시험이 통과했고(1,604, lib의 `persist_main` 시험 포함), `task verify`도
  통과했다.
- `src/test` 전체에서 main이 트리 경로에 남는 것은 22건이다(Fable 리뷰 집계). 사유는 generator 호출,
  `declare_local PartialVector`, `set_global`, `suspend_`다.
- Fable 리뷰: MIR main 경로와 공통 경로 모두 버그가 없다. REPL 이월 지역 변수를 중첩 블록 · 루프 뒤에 선언하는 것, 여러
  레지스터 구조체, 스택 성장 중에 `&x`를 쥐고 있는 것 등으로 시험했다.

열일곱 번째 조각(2026-12-17): generator

- 몸체: Body 종류는 `generator`다. 반환 칸(지역 변수 0)은 `?T`로 둔다. `ret_gen` 때는 VM이 generator 포인터를 쓰고,
  `yield`마다 `set_ret`이 `?T`를 쓴다. `?T`는 포인터보다 작지 않다(`emit.pushFuncBlockCommon`).
- 모델: `return_gen`에 재개 블록 `resume_`를 더했다(정상 후속은 `resume_`와 deinit 블록이다. deinit을 side code로 둔
  것은 처음 꼴이다. 아래 항목). 마지막 `yield`(`ret_y`의 끝 표시)는 새 terminator `yield_end`이고, 이어지는 `yield`는
  `suspend_`(kind `yield`, `resume_`, `deinit`)다. `suspend_`의 `end`는 없앴다.
- deinit 코드는 `ret_gen` · `yield`마다 따로 내린다(`lowerSideCode`). sema가 그 자리에 살아 있는 지역 변수를 소멸하고
  `yield_end`로 끝내는 코드다.
  - VM은 `ret_gen` · `ret_y`의 바로 다음 명령을 deinit pc로 읽고, 오프셋 자리를 재개 pc로 읽는다. 그래서 deinit 블록을
    정상 후속의 첫째로 두어 배치가 명령 바로 뒤에 놓게 한다(트리 경로와 같음).
  - 재개 오프셋은 재개 블록이 놓일 때 고친다(fixup `resume_gen` · `resume_y`, u16을 넘으면 컴파일 오류). deinit 코드가
    없으면 오프셋이 4(`ret_y`) · 5(`ret_gen`)이고, VM은 이것을 deinit 없음으로 읽는다.
  - 처음에는 deinit 코드를 side code로 몸체 뒤에 두고 `jump`로 갔다. 리뷰가 긴 직선형 generator(9,000줄)에서 그 `jump`가
    32767칸을 넘어 컴파일 오류가 되는 회귀를 찾았다.
  - `ret_gen`의 프레임 끝은 트리 경로처럼 `endFunc`가 프레임 크기로 고친다(`ret_gen_pc`).
- 호출: generator 함수를 호출할 때는 반환 칸을 `?T` 크기까지 잡는다. `gen_next` · `gen_end`는 callee `gen_next` ·
  `gen_end`의 호출 terminator다(`genGenCall`). 반환 칸, 호출 정보 4칸, 포인터 배치, cancel site는 트리 경로와 같다.
- 예제 `fiber` · `happy` · `next_prime`의 generator와 main이 MIR로 간다. 남은 것은 core의 `await_` ·
  `fiber_resume`뿐이다.
- 명령 수(Debug, `-Dmir -Dno-inline`, 이 조각 전과 비교): happy +73(`main` 311 → 384), next_prime +66. 늘어난 것은 거의
  `mov`(happy `main` 14 → 115)이고, 호출 인자 · 결과의 `mov`(아래 "남은 것" 2)다.
- 시험은 `concurrency/generator_values.cy`다. 여러 레지스터 `yield`, `yield`를 건너 사는 관리 지역 변수, 멈춘 채 버린
  generator의 deinit 코드, 함수 값으로 부른 generator를 본다.
- Fable 리뷰: MIR만의 동작 버그는 없다. 중첩 루프 · `switch` 안의 `yield`, 넓은 `?T`, 모든 멈춤 자리의 drop, 실행 중 ·
  멈춤 중 fiber의 cancel, 스택 성장, 인라인 켠 빌드를 보았다. 리뷰가 찾은 위 deinit 배치 회귀를 고쳤다.
  - 두 경로 공통의 N-94를 고쳤다(`emit.callRetSlotType`). 함수 값으로 부른 generator의 프레임이 호출자의 지역 변수를
    덮는 결함이었다.
  - 값으로 끝난 generator를 `for`로 돌리면 다음 `next`가 'The generator is already done.'으로 panic한다. 이것은 언어
    결정이라 남겼다.

열여덟 번째 조각(2026-12-17): `await` · `suspend` · `fiber_resume`

- `await`: terminator `suspend_`(kind `await_`, `value`는 future)다. VM은 멈춘 fiber를 `await` 명령 자체에서 다시 돌리고
  그때 future 레지스터를 다시 읽는다. future 임시 값의 storage는 문장 끝(재개 블록)까지 살아 있어서, 그 사이에 다른 값이
  레지스터를 쓰지 않는다. 메모리에서 읽어 scratch에 둔 future는 살아 있는 지역 변수가 덮지 않으므로 포인터 배치에 따로
  표시한다(`markSiteSlot`). 배치와 cancel site는 `await` 명령의 pc다(`bc_gen.gen_await`).
- `suspend`: terminator `suspend_`(kind `suspend_`)다. 다음 명령에서 재개하므로 배치와 cancel site는 `suspend` 다음
  pc다.
- `fiber_resume`: callee `fiber_resume`의 호출 terminator다. 재개한 fiber는 제 스택에서 돌고 이 프레임은 그 아래에 없다.
  그래서 포인터 배치도 cancel site도 없다(pad 안이어도 `.keep`을 만들지 않는다). 결과는 목적지 레지스터에 바로 쓴다.
- 시험은 `concurrency/fiber_stop_sites.cy`다. 중첩 루프 · `continue` · `break` 사이의 `suspend`, 루프 안의 `await`, 지역
  변수를 둔 채 `suspend`에서 취소된 fiber의 drop을 본다.
- 집계(`src/test`와 예제 1,698 파일, Debug `-Dmir -Dno-inline`의 `-v`): 트리 경로에 남는 함수는 여섯뿐이다. core의 `run`
  · `await`는 모두 MIR로 간다.
  - `large operand before a call`: `call_large_struct_frame.cy`의 둘(2단계)
  - 크기 0 전역 변수의 `set_global`: `global_empty.cy`의 `main` · `@init`
  - `declare_local PartialVector`: `core/Slice.cy` · `core/PartialVector.cy`의 `main`
- Fable 리뷰: MIR만의 버그도 공통 버그도 없다. scope fiber가 부모 스택의 borrow를 든 채 `suspend`에 서 있을 때의 스택
  성장, generator와 클로저 안의 `suspend` · `await`, pad 안의 resume, `@deinit` 안에서 멈춘 fiber의 cancel을 보았다.
- 알아 둘 불변식: `suspend` 바로 다음 명령이 제 pc를 cancel site로 쓰면(인자 없는 호출) `cancel_table`에 같은 pc가 둘
  생기고 `thread.get_cancel_pad`는 아무것이나 고른다. 두 pad가 늘 같아 지금은 문제가 없다(두 경로 공통).

열아홉 번째 조각(2026-12-17): `[..N]T`와 크기 0 전역 변수의 대입

- 크기 0 전역 변수의 `set_global`: 값만 평가한다(`lowerVoid`). 전역 변수의 주소는 읽지 않는다. 트리 경로는 주소를
  계산하고 0바이트를 쓴다.
- `[..N]T`(`partial_vector`)를 값 타입으로 받는다(`isValue`). `init`은 길이(`i64`, 0) 뒤에 원소(8부터)를 두는 `init`
  aggregate로 내고, `mir_bc.initFields`가 그 배치를 준다. 나머지는 `push_struct_init_to`가 0으로 채운다(트리
  `gen_init_to`와 같은 `memsetz`).
- 같이 찾은 두 경로 공통의 결함 N-95: `[..N]&T`의 원소가 스택이 옮겨질 때 고쳐지지 않았다. `mark_stack_ptr_bytes` ·
  `may_hold_stack_ptr`에 `partial_vector`가 없었기 때문이다. `fd84fce1`에서 고쳤고 시험은
  `types/partial_vector_stack_grow.cy`다.
- 이로써 `src/test`와 예제에서 트리 경로에 남는 함수는 `large operand before a call`의
  둘(`call_large_struct_frame.cy`)뿐이다.
- Fable 리뷰: 두 커밋 모두 버그가 없다. 소멸자 원소의 덮어쓰기와 오류 전파, `[..N]&T`를 struct 필드 · option · 인자 ·
  반환 칸 · fiber에 두고 스택을 키우는 것, `[..8000]int`, 크기 0 전역 변수의 모든 꼴을 보았다.
  - 시험 밖에서 트리 경로에 남는 꼴: 크기 0 전역 변수 읽기('global E'), 소멸자 있는 크기 0 전역 변수의 대입, `&[..N]T`의
    `Ptr[T]` 변환('add').
  - 두 경로 공통의 제약: 관리 원소 `[..N]T`의 복사(`q := pv`)는 실행 시간에 'Unsupported: [..3]str'가 난다. core
    `@copy`에 `partial_vector` 분기가 없기 때문이다.

남은 것(덮는 범위를 넓힐 순서)

1. 큰 피연산자(`large operand before a call`): 2단계에서 인자 칸에 바로 평가한다.
2. 남은 `mov`: 피연산자 자리의 재해석(`as[Raw] x`)이 임시 값과 `mov`를 남긴다(`int.umul` · `Ptr[T].+`의 명령이 2개
   늘어남). 호출 인자는 임시 값에 계산한 뒤 인자 칸으로 옮기고, 호출 결과는 반환 칸에서 임시 값으로 옮긴다. 인자 칸은
   블록의 다른 임시 레지스터와 겹쳐서 지금의 배정으로는 미리 정할 수 없다. 2단계의 복사 전파나 레지스터
   합치기(coalescing)로 없앤다.
3. 컴파일 시간: 위 "측정"의 줄일 방법을 쓴다. 인라인을 끈 빌드끼리 트리 경로 대비 +5% 안이 목표다.

### 2단계 (2026-12-17 시작, 진행 중)

첫 조각(2026-12-17): 인라인

- 자리: 계획은 "MIR 패스"였지만 lowering 중에 한다(`mir_lower.lowerInline`). 트리 경로처럼 callee의 트리 IR을 호출자의
  Body에 바로 내린다. MIR 대 MIR 패스로 하려면 callee마다 Body를 따로 내려 두고(캐시) 지역 변수와 블록 번호를 옮겨
  붙여야 한다. 컴파일 시간 예산(5절)이 빠듯한 지금은 같은 일을 두 번 하는 셈이다. 인라인 판단을 다른 최적화 뒤로 미룰
  필요가 생기면 그때 옮긴다.
- 조건: 트리 경로와 같다(`bc_gen.can_inline` · `inline_cost_fits`, `project_bc_inline.md` 1 ~ 5단계). 핫 판정의 루프
  깊이는 `Lowerer.loop_depth`로, 오류 경로는 `cold_depth`(`bc_gen.stmts_end_in_never`)로 본다. pad 안은 인라인하지
  않는다(트리의 `cold_depth`). 프레임 크기 한도(`inline_max_reg_end` 160)는 배정 전이라 알 수 없다. 그래서 반환값,
  매개변수, 살아 있는 지역 변수, 임시 값의 레지스터 합으로 어림한다.
- 내리기: 인자는 호출처럼 평가하고(`lowerArgs`) 매개변수마다 새 지역 변수에 대입한다. 타입이 비트만 같으면
  `bitcast`한다(`Ptr`를 `&T`로).
  - callee의 트리 IR 지역 변수 id는 `ir_base`부터, `break` · `continue`의 block offset은 `scope_base`부터 센다.
  - `set_ret`은 반환 임시 값에 쓴다. `ret`은 callee 지역 변수의 `storage_dead` 뒤에 이어지는 블록으로 가는 `goto`가
    된다. 몸체 뒤에서 반환 임시 값을 목적지로 옮긴다.
  - callee의 `nop_label`은 다른 chunk의 IR 버퍼에 있어서 내지 않는다.
- cancel: callee 안 지점의 pad는 callee chunk에서 찾고, 그 pad의 `ret`은 인라인한 호출의 pad로 가는 `goto`다(트리
  `push_cancel_site`의 parts 사슬).
  - 호출의 pad는 처음 필요할 때 호출 시점의 지역 변수 대응으로 내린다(`callCancel`). 미리 내리면 아무 지점도 가지 않는
    블록이 남아 검증기가 거부한다.
  - 섞임 규칙(모두 pad · 모두 keep, 아니면 항목 없음)은 종류만 먼저 따진다(`callCancelKind`).
- 디버그: 문장과 terminator마다 `inline_site`를 둔다(`Body.inline_sites`, 부모 site 포함).
  - `mir_bc`는 site마다 `funcs_debug` 항목을 만든다(`initSites`). 그리고 배치된 순서대로 내보내며
    `ByteCodeBuffer.inline_sites`에 구간을 열고 닫는다(`enterSite`).
  - 블록 배치 때문에 한 site가 여러 구간이 될 수 있다. 그래도 구간이 site처럼 중첩되고 시작 순서로 쌓이므로
    `debug.getInlineSite`가 그대로 읽는다.
  - 디버그 심볼은 `Chunk.mir_inline`의 프레임으로 만들고(`pushFailableDebugSym`), 진단 위치는 가장 바깥 호출 노드로
    한다.
- 덮는 범위: 인라인을 켠 `-Dmir`에서 예제 셋 `fmt` · `port_scanner` · `collatz`의 모든 함수가 MIR로 간다. 1단계까지는
  인라인할 호출이 있는 함수가 트리 경로에 남았다.
- 명령 수(Debug, 인라인 켬, 트리 경로 대비): fmt 28,261 → 29,986(+6.1%), port_scanner 31,963 → 36,140(+13.1%), collatz
  8,028 → 8,699(+8.4%). 늘어난 까닭은 둘이고, 다음 조각인 복사 전파가 없앨 몫이다.
  - 매개변수 바인딩과 반환 임시 값의 `mov` 사슬이 생긴다.
  - 트리의 `&local` 인자 바인딩이 없다. 이것은 매개변수를 지역 변수 자체로 묶어 `p.*.f`를 레지스터 필드로 읽는
    것이다(`addr_of_local_arg`).
- 시험은 `functions/inline_cancel.cy`다. 인라인한 몸체 안에서 멈춘 fiber를 취소하면 callee 지역 변수, 호출자 지역 변수
  순서로 정리하는지와, 루프 안의 인라인을 본다.
- 세 빌드의 전체 시험(1,609)과 `task verify`가 통과했다.
- Fable 리뷰: 이 조각의 버그는 없다. 3단 중첩 · 루프 · 뒤로 밀린 cold 블록의 트레이스, 중첩 인라인 안의 cancel과 keep
  사슬, 재귀 한 단계, `x = f(x)` · `p = f(&p)`, generator · 람다 · main, 큰 struct 인라인 3,000회를 보았다.
  - 반영한 것: 인자 수와 매개변수 수가 다르면 내리지 않는다.
  - 트리 경로만의 기존 결함 N-96(인라인된 몸체의 pad 안 panic 트레이스가 뭉개짐)을 등록했다. MIR은 pad 문장에도 site를
    달아 옳게 펼친다.
- 측정(ReleaseSafe, 인라인 켬, `bench_baseline.sh`, 트리 경로 → MIR): 본문 시간은 fib 20.2 → 23.5 ms(+17%), for 27.0 →
  38.4(+42%), string/index 53.5 → 53.5, heap 19.7 → 25.1(+28%), alloc 530 → 597(+13%), fiber 19.3 → 23.5(+21%)다.
  `cyber compile`은 fmt 22.3 → 27.6 ms(+24%), port_scanner 23.3 → 30.7(+32%)이고, `print(1)`은 7.1 → 7.6이다.
  - 인라인으로 핫 함수가 MIR로 오면서 `mov` 사슬이 핫 루프에 들어갔다. 1단계 완료 기준(벤치 ±3%)과 2단계 완료 기준을
    맞추려면 복사 전파와 레지스터 합치기가 먼저다.
  - 컴파일 시간에는 인라인한 몸체마다 내리기와 배정을 다시 하는 비용이 더해졌다.

둘째 조각(2026-12-17): 레지스터 합치기(`src/mir_coalesce.zig`)

- 복사 전파는 MIR을 고쳐 쓰는 패스로 하지 않고 레지스터 배정에서 한다. `d = s`(`use`, 같은 크기 타입 사이 `bitcast`)의
  두 지역 변수가 서로 다른 값을 쥐는 때가 없으면 같은 레지스터를 준다. 그러면 `push_mov`가 제자리 이동을 건너뛰어
  `mov`가 사라진다. MIR을 고치면 `s`의 저장소 lifetime(`storage_dead`)을 늘려야 하지만, 배정에서 하면 lifetime 표시를
  그대로 둔다.
- 간섭: 저장소가 아니라 값이 다시 읽히는지를 보는 역방향 값 활성 분석으로 구한다. Chaitin 꼴이다.
  - 쓰기는 그 뒤에 살아 있는 지역 변수와 간섭한다. 복사의 원본은 뺀다.
  - 복사가 아닌 쓰기는 자기 피연산자와도 간섭한다. 한 문장을 여러 명령으로 내며 목적지를 먼저 쓰는 경우가 있기 때문이다.
  - 주소가 잡힌 지역 변수는 뺀다.
  - 호출 목적지는 `next` 간선에서만 쓰기로 본다. pad는 옛 값을 보기 때문이다.
  - `trunc`는 복사가 아니다. 명령이 좁은 피연산자를 제 레지스터에서 확장하기 때문이다(`genCompare`, `widthBin`).
- 묶음: 복사를 프로그램 순서로 보며 union-find로 합친다. 묶음은 멤버 저장소 범위의 hull을 한 구간으로 받고, 선형 스캔은
  가장 먼저 시작하는 멤버(lead)에게 레지스터를 준다. 파라미터가 든 묶음은 파라미터 레지스터를 쓴다. 파라미터의 포인터
  배치는 `beginFunc`가 한 번 표시한다. 그래서 이런 묶음은 스택 포인터를 담을 수 있는지가 파라미터와 같은 멤버만 받는다.

셋째 조각(2026-12-17): 호출 칸 배치

- 트리 경로는 인자를 인자 칸에 바로 계산하고 결과를 반환 칸에 둔 채 쓴다. MIR은 인자를 임시 값에 계산해 칸으로 옮기고,
  결과도 칸에서 옮겨 왔다.
- `Gen.wantFrameSlots`가 호출마다 칸을 받을 lead를 고른다. 대상은 목적지와, 호출 뒤에 값이 필요 없는 인자다. 목적지는 그
  묶음이 cancel pad에서 옛 값으로 읽히지 않고 주소가 잡히지 않아야 한다.
  - 선형 스캔은 그 lead를 처음 만날 때, 호출 시점까지 사는 구간 위로 프레임 시작을 정한다. 칸이 비어 있으면 거기 둔다.
  - 생성할 때 `frameStart`가 다시 검사한다. 저장소가 살아 있는 지역 변수가 모두 그 호출의 칸에 제자리로 있거나 프레임
    아래에 있으면 그 자리를 프레임으로 쓴다. 아니면 예전처럼 옮긴다.
  - `genCall`은 칸을 모두 잡은 뒤에 값을 옮긴다.
- 리뷰가 찾은 회귀: 주소가 잡힌 목적지를 반환 칸에 두면, callee가 결과를 쓴 뒤에 도는 소멸자가 포인터로 그 지역 변수를
  고친다(`s = f(&s)`). 그래서 목적지 묶음의 모든 멤버가 분석 대상일 때만 반환 칸에 둔다. 트리 경로는 주소가 잡힌
  목적지도 일부러 반환 칸에 둔다(N-98, 시험 `functions/call_dest_address.cy`는 MIR 빌드만). 같이 찾은 두 경로 공통의
  결함 N-97(`^Generator`를 돌려주는 일반 함수의 반환 칸 크기)을 고쳤다.

넷째 조각(2026-12-17): 주소 전달(`src/mir_opt.zig` `forwardAddrs`)

- 모든 쓰기가 한 지역 변수 `x`의 주소인 지역 변수 `p`를 찾아, `p.*.rest`를 `x.rest`로 바꾼다. 복사 · `bitcast` 사슬도
  그런 쓰기에 들고, `p` 자신은 주소가 잡히지 않아야 한다. 그러면 인라인한 메서드의 `self = &&arr`가 `arr`의 레지스터
  필드를 바로 읽는다(트리의 `addr_of_local_arg`). 더 읽히지 않는 `p`의 쓰기는 `undef`(코드 없음)로 바꾸고, 사슬을 따라
  되풀이한다.
- 리뷰 반영: `x`의 저장소가 모든 경로에서 살아 있는 지점에서만 바꾼다(앞방향 must 분석, `mir.verify`와 같은 꼴).
  안전하지 않은 코드에서는 인라인된 함수가 지역 변수의 `Ptr`를 돌려줄 수 있다. 이때 `x`가 끝난 뒤에 `x`를 쓰게 되어
  trace 빌드의 검증이 panic했다.
- 리뷰(조각마다 Fable, 트리 경로 대비 차등 퍼징 포함): 합치기에서는 재현되는 버그가 없었고, 잠재 위험 셋(`trunc` 복사,
  pad 간선의 목적지 kill, 파라미터 묶음의 비포인터 멤버)을 막았다. 칸 배치에는 위의 회귀를, 주소 전달에는 위의 저장소
  범위를 반영했다.

컴파일 시간(2026-12-17)

- 세 패스를 더한 뒤 `cyber compile`이 1단계 대비 fmt +22%, port_scanner +30%였다. 함수별 계측과 xctrace(Time Profiler)로
  원인을 보았다. 큰 함수(인라인한 몸체가 든 `indent` · `@destruct`)의 문장 수에 비례하는 순회가 원인이었고, 고정점 반복
  수는 작았다(함수당 1 ~ 3).
- 합치기: 복사 쌍과 주소 잡힌 지역 변수는 가벼운 `scan`으로 먼저 찾는다. 대상 지역 변수가 있을 때만, 그 지역 변수를
  건드리는 문장만 사건으로 남긴다. 블록마다 gen · kill과 후속 블록 목록을 미리 만든다. `Stmt` · `Terminator`는 값이
  아니라 포인터로 받는다. 큰 union 복사가 가장 뜨거웠기 때문이다. fmt에서 2.65 → 2.05 ms다.
- 주소 전달: 주소 수집, 읽기 수, 후보 자리(`p.*...`)를 한 번의 순회로 모으고, 복사만 고정점으로 다시 본다. 저장소 must
  분석은 gen · kill로 하고, 바꾸기는 후보가 있는 블록만 걷는다. 내리기는 지역 변수 전체의 주소를 만들 때
  `Body.local_addrs`를 세운다. 이것이 없으면 바로 돌아간다(fmt 함수 732개 중 207개만 들어감).
- 결과(ReleaseSafe, hyperfine `-N -w 5 -r 60`): fmt 29.2(1단계) → 32.2 ms(+10%), port_scanner 33.3 → 37.3 ms(+12%). 트리
  경로는 24.5 · 26.5 ms다. 정규화 바이트코드는 예제 67개 모두 같다.
  - 남은 몫은 합치기 약 2 ms와 주소 전달 약 1 ms다. 2단계 예산(단계 전 대비 5%)을 아직 넘는다. 1단계 자체도 트리 대비
    +20%라 예산 밖이었다(위 인라인 조각의 측정).
  - 다음 후보는 둘이다. 하나는 내리기에서 복사 쌍과 주소 정의를 기록해 첫 순회를 없애는 것이다. 다른 하나는 저장소
    고정점(`assignRegs`)과 값 활성 분석을 한 순회에 하는 것이다.
- 본문 시간(ReleaseSafe, `bench_baseline.sh`, 트리 → 1단계 → 지금): fib 20.1 → 23.6 → 19.6 ms, for 27.1 → 38.6 → 24.6,
  string/index 53.5 → 53.6 → 53.5, heap 19.7 → 25.1 → 17.7, alloc 531 → 597 → 535, fiber 19.3 → 23.4 → 19.8. 모두
  1단계보다 낫고, 트리 대비 ±3% 안이거나 빠르다(for −9%, heap −10%). 같은 실행의 `cyber compile`은 port_scanner 23.5 →
  30.8 → 35.0, fmt 22.2 → 27.4 → 29.9이고, `print(1)`은 7.0 → 7.7 → 7.7, `use os`는 9.1 → 9.7 → 10.2다.
- Fable 리뷰: 부모 커밋과 다르게 결정하는 경우가 없다. 코퍼스 `.cy` 1,725개의 ReleaseSafe · Debug 덤프와, 퍼저 넷 12,000
  시드의 덤프와 실행 출력으로 확인했다. 세 빌드의 전체 시험이 통과했다.

컴파일 시간 둘째(2026-12-18, `7ac3b4e5`)

- 계측: 함수별 타이머와 단계별 누적으로 쟀다(임시, 커밋 안 함). fmt 한 번(731 함수, MIR 문장 39.8k개, 그중 storage 표시
  26k개)에 든 시간은 다음과 같다. 트리 경로의 `genAll` 전체는 3.4 ms다.
  - 내리기 2.5 ms, 주소 전달 1.2, 저장소 고정점 1.0
  - 합치기 2.0(첫 순회 0.25, 사건 해독 0.62, gen/kill 0.21, 값 활성 0.38, 간섭 0.25, 합침 0.11)
  - 선형 스캔 · 칸 배치 0.7, 방출 3.3 ms
- 저장소 범위: 전에는 블록마다 살아 있는 지역 변수 전부의 범위를 늘렸다. 이제 살아 있는 동안에는 범위의 끝을 미뤄 두고,
  블록 경계에서 들고 나는 지역 변수만 처리한다. 앞 블록 끝 집합과 이 블록 시작 집합의 워드 차가 그것이다. side 코드는
  예전 방식이다. 1.0 → 0.7 ms다.
- 합치기: 첫 순회를 `assignRegs`의 저장소 순회 첫 바퀴에 얹었다(`mir_coalesce.Scan`). gen/kill은 사건 해독과 한 순회에
  하고, storage · nop 문장은 해독 전에 건너뛴다. 간섭은 대칭 행렬 대신 쓰기 지역 변수의 방향 행(`writes`)과 묶음 멤버
  집합(`members`)으로 둔다. 쓰기마다 비트를 하나씩 세우던 것이 워드 합집합 하나가 된다. 값 활성 고정점은 마지막 방문
  뒤에 후속의 live-in이 바뀐 블록만 다시 본다.
- 주소 전달: 장소마다 다시 switch하던 `PlaceIter`를 직접 방문(`stmtPlaces` · `termPlaces`)으로 바꾸고, must 분석을 원시
  워드와 작업 목록으로 바꿨다. 1.2 → 0.77 ms다.
- 호출 지점 포인터 배치(`setSiteLayout`)는 살아 있는 지역 변수와 `sp_set`의 워드 교집합만 돈다.
- 해 보고 버린 것: storage 표시를 첫 순회에서 목록으로 모아 must 분석의 gen/kill이 문장을 다시 돌지 않게 해 보았다. 측정
  차이가 없었다.
- 결과(ReleaseSafe, hyperfine `-N -r 80`, 같은 실행, 트리 → 1단계 → 이전 → 지금): fmt 22.2 → 27.3 → 30.1 → 28.6 ms(1단계
  대비 +4.8%, 예산 안), port_scanner 23.3 → 30.7 → 35.0 → 33.4 ms(+8.8%, 예산 밖). 정규화 바이트코드는 `.cy` 1,704개
  모두 이전과 같다.
- 세 빌드(기본 · `-Dmir` · `-Dmir -Dno-inline`)의 전체 시험이 통과했다. Fable 리뷰: 다섯 변경 모두 이전과 같은 결과를
  낸다. 코드를 대조하고 무작위 생성 프로그램 1,500개의 덤프를 비교했으며 차이는 0이었다. 참고로 `coalesce`는 같은 body의
  `Scan`이 먼저 돌았다는 전제에 기댄다(호출처는 `assignRegs` 하나).
- port_scanner에서 1단계 대비 남은 몫은 합치기 약 1.7 ms와 주소 전달 약 1.1 ms다(400회 프로파일). 다음 후보는 셋이다.
  - 내리기가 복사 쌍과 주소 정의를 기록해 둔다. 주소 전달이 `undef`로 바꾼 정의는 빼야 한다.
  - 문장 수 자체(storage 표시가 65%)를 줄이는 표현을 쓴다.
  - ReleaseSafe의 해제 메모리 채우기(`DebugSym` 표 · 블록 문장 목록 증가, 트리와 공통 약 0.3 ms)를 줄인다.

컴파일 시간 셋째(2026-12-18)

- 프로파일(port_scanner 400회, `record.sh`): 1단계보다 늘어난 몫은 합치기 약 700 샘플, 주소 전달 476, `wantFrameSlots`
  95, `assignRegs` 자체 +130이었다. 함수 501개에 고르게 퍼져 있어서 한 곳을 고치는 것으로는 줄지 않는다. `Stmt`는
  136바이트이고 문장의 65%가 storage 표시다. 그래서 패스마다 표시를 건너뛰려고 큰 문장을 훑는 비용이 컸다.
- storage 표시를 문장에서 빼서 `Block.marks`(`Mark{at, local, live}`, 12바이트)에 두었다. `at`은 표시 바로 뒤에 오는
  문장의 번호다(`stmts.len`이면 terminator 앞). 문장은 append만 되므로 `at`이 어긋나지 않는다.
  - 출력기는 예전처럼 문장 사이에 찍는다.
  - 검증기는 순서가 틀리거나 terminator를 넘는 표시를 `bad_mark`로 알린다.
  - `assignRegs`의 위치는 k번째 표시를 `pos + at + k + 1`에 두어 예전과 같다.
  - 방출에서 표시는 `enterSite`를 거치지 않는다. 코드를 내지 않으므로 빈 site 조각만 줄어든다.
- 후속 목록 표: `Body.buildSuccs`가 블록마다 후속을 `successors()` 순서(호출의 `next` 먼저)로 한 번 만들고, 주소 전달 ·
  합치기 · 저장소 범위가 함께 쓴다. terminator 없는 블록은 후속 없음으로 두어 검증기가 `no_terminator`를 알리게 한다.
- 선형 스캔: pinned 범위를 넣을 때 매번 정렬 삽입하던 것을 append 뒤에 한 번 정렬하게 바꾸고, 끝난 범위는 한 번의
  압축으로 제거한다. `setCopy`는 두 타입이 같으면 크기 비교를 건너뛴다. 이 둘과 후속 표는 측정 차이가 거의 없었고, 표시
  분리가 약 0.8 ms를 줄였다.
- 해 보고 버린 것: `Scan`과 합치기의 문장 해독을 한 번으로 줄이는 것이다. 예상 이득이 0.1 ~ 0.15 ms로 복잡도에 비해
  작다.
- 결과(ReleaseSafe, hyperfine `-N -w 10 -r 200`, 같은 실행, 트리 → 1단계 → 이전 → 지금): port_scanner 23.3 → 30.6 → 33.1
  → 32.0 ms(1단계 대비 +4.8%, 예산 안), fmt 22.0 → 27.1 → 28.6 → 27.8(+2.5%), `print(1)` 7.3 → 7.8 → 7.8 → 7.7, `use os`
  9.4 → 9.9 → 10.2 → 10.1. 명령어 수는 port +1.4%, fmt +1.6%다. 남은 몫은 합치기 자체와 주소 전달이다.
- 정규화 바이트코드는 `.cy` 1,704개 모두 이전과 같다. 세 빌드의 전체 시험과 lib 시험(기본 · `-Dmir`)이 통과했다. Fable
  리뷰: 세 빌드에서 디버그 표(`inline_sites` · 포인터 · 취소 표)까지 레지스터 번호 수준으로 같다(1,704개, 차이 0).
  리뷰가 찾은, lib 시험이 종결된 블록에 표시를 넣던 것(assert)을 고쳤고, `buildSuccs`가 검증기보다 먼저 panic하던 것도
  고쳤다.

남은 복사 줄이기(2026-12-18)

- 먼저 바로잡은 것: HANDOFF의 "fiber +2%" 진단에 쓴 `zig-out-mir`는 합치기 전(12-17 오후) 빌드였다. 새로 빌드하면 MIR
  경로의 명령 수가 트리보다 적다(ReleaseSafe fmt 27,423 → 25,895, port_scanner 30,579 → 29,240). 점프가 점프로 가는
  사슬도 fmt에 45개뿐이다(트리 530개). 그래서 `goto`만 있는 블록 이어 붙이기(4절 2단계 3번의 남은 몫)는 얻을 것이 작아
  미뤘다. 대신 핫 경로 함수를 트리와 나란히 비교해 남은 `mov` 꼴 셋을 고쳤다. 아래 세 항목이다.
- 파라미터 묶음의 포인터 배치: `Generator.next`의 `_2 = bitcast copy _1 to Ptr`(`_1: &Generator`)가 합쳐지지 않아
  `gen_next` 앞에 `mov`가 남았다. 파라미터 묶음은 멤버의 타입이 파라미터와 같아야 했기 때문이다. 그런데
  `mark_stack_ptr_regs`는 단일 포인터(`&T` · `Ptr[T]` · ex borrow)를 타입과 관계없이 같은 칸 표시로 남긴다. 그래서 같은
  배치면 합친다(`mir_coalesce.sameLayout`).
- 인라인 인자: 전에는 인자를 모두 임시 값에 계산한 뒤 매개변수로 옮겼다. 이제 매개변수에 대응하는 지역 변수를 먼저 열고
  인자마다 그 지역 변수에 바로 계산한다. 트리가 인자를 매개변수 칸에 바로 계산하는 것과 같은 꼴이다.
  - 매개변수의 주소가 잡히면(`str`의 `copy_str` · `dtor_str`) 합치기가 손을 못 대 `const_str` 뒤에 `mov_3`가 남았다.
    이것이 사라진다.
  - 왼쪽부터 하나씩 읽어 담으므로 `lowerArgs`의 순서 규칙(뒤 인자가 바꿀 수 있는 지역 변수는 먼저 읽기)이 그대로
    지켜진다. 인라인 호출에서는 '큰 피연산자' 거부도 없어진다.
  - 타입만 다른 같은 크기 값(`lowerInto`의 `bitcast`)은 임시 값 대신 `lowerOperand`로 읽는다.
  - 시험은 `functions/inline_arg_order.cy`다.
- 필드 하나 struct: `w = init W {move x}`(필드가 struct 전체)를 합치기에서 복사로 본다(`wrapOf`). `BorrowMark_`처럼 값을
  감싸는 struct의 `call → init → move` 사슬이 `mov` 하나가 된다. `genInit`은 이미 제자리에 있는 필드를 임시 값으로
  옮기지 않는다.
- 남은 것: `@borrow_mark`처럼 인라인된 몸체 안에 있는 호출의 인자 칸 배치다. 선형 스캔은 원하는 lead를 처음 만날 때,
  그때 활성인 구간으로 프레임 시작을 정한다. 그래서 뒤에 시작해 호출 뒤까지 사는 지역 변수(주소 잡힌 `str` 매개변수)가
  끼면 칸을 못 쓰고 옮긴다(`copy_str` 뒤 `mov_3`). 트리도 이 자리에서 스칼라 인자 넷을 옮긴다.
- 결과(ReleaseSafe): 명령 수는 fmt 25,895 → 25,690, port_scanner 29,240 → 28,924, collatz 7,402 → 7,300이다.
  - 본문 시간(`bench_baseline.sh` 두 번, 트리 → 이전 → 지금): fib 20.7 → 20.1 → 19.6 ms, for 27.1 → 24.7 → 24.9, heap
    19.8 → 17.8 → 17.5, alloc 540 → 540 → 527, fiber 19.4 → 19.8 → 19.5.
  - `cyber compile`(hyperfine `-N -w 10 -r 150`, 1단계 → 이전 → 지금): port_scanner 31.2 → 32.9 → 33.0 ms, fmt 27.6 →
    29.4 → 28.4(잡음 범위, 이전과 차이 없음).
- 세 빌드의 전체 시험이 통과했다. Fable 리뷰: 재현되는 버그는 없다. `.cy` 1,703개의 실행을 트리와 비교했고, Debug
  검증기를 돌렸고, 바뀐 함수 4,364개 중 늘어난 48개를 확인했다. 단일 포인터 배치 주장(32비트 `ptr_hi` 포함)과 스택 이동
  패치도 확인했다. 리뷰의 차등 시험 둘을 `memory/coalesce_ptr_stack_move.cy` ·
  `functions/inline_ptr_args_stack_move.cy`로 옮겼다. 위험으로 남긴 것은 둘이다.
  - 인자 안 중첩 인라인의 `regEstimate`가 바깥 호출의 이미 평가한 매개변수를 세지 않는다. 어림이라 정확성과는 무관하다.
  - 서로 다른 zero-size 타입의 인자는 이제 트리로 물러난다.

기본 전환(2026-12-18)

- 측정(ReleaseSafe, hyperfine, 같은 실행, 트리 → MIR): `use os` + `print(1)` 9.1 → 9.9 ms(+9.4%), `print(1)` 7.0 →
  7.6(+8.6%), `cyber compile` port_scanner 23.3 → 31.8(+37%), fmt 22.1 → 28.0(+26%).
  - 프로파일(startup 1,500회, port_scanner 400회)에서 코드 생성은 startup 0.38 → 1.13 ms, port_scanner 4.4 → 13 ms다.
  - startup에서 더 든 몫은 내리기 0.28, 배정 0.39(합치기 0.15 포함), 방출 0.21, 주소 전달 0.05, `beginFunc` 0.06 ms로 한
    곳에 몰리지 않는다.
  - 함수 204개가 모두 MIR로 가므로(`-v`에 트리로 남는 함수 없음) 이중 작업은 없다.
- 해 보고 버린 것: 내리기 뒤의 블록 정리(빈 `goto` 블록 건너뛰기, `goto` 하나로만 닿는 블록 붙이기, 번호 압축)다. 블록의
  약 25%가 문장 없이 `goto`로 끝난다(startup 1,421개 중 346개). 정리로 블록 수를 30% 줄였지만 시간은 ±1%였다. 패스들의
  비용은 블록 수보다 지역 변수와 문장 수를 따른다.
- 사용자 결정으로 예산을 startup +10% 이하로 조정하고(5절) `-Dmir`를 기본으로 켰다. 트리 경로는 `-Dmir=false`로 남긴다.
- 함수 단위 대체: 네이티브(64비트)에서는 `.cy` 코퍼스 전체(`src/test` · `examples`)에서 두 함수만 트리로
  남는다(`functions/call_large_struct_frame.cy`, 'large operand before a call').
  - wasm32에서는 함수의 약 75%가 남는다(fmt 894개 중 675개, startup 344개 중 154개). 포인터와 borrow가 4바이트라
    `parameter type Ptr` · `Borrow` · `ExBorrow`, `argument type`, `return type`으로 물러난다.
  - 그래서 MIR이 32비트 값을 덮기 전에는 트리 경로를 지울 수 없다. 4절 1단계의 "한 릴리스 뒤"를 이것으로 미룬다.
  - `functions/call_dest_address.cy`는 64비트에서만 돈다. wasm에서는 `main`이 트리로 가서 N-98의 동작을 보인다.
- 시험: `task verify` 16단계가 통과했다. wasm behavior는 위 시험을 64비트로 묶은 뒤 다시 돌려 1,509개가 통과했다.
- 남은 2단계 항목: SROA라 부른 레지스터 필드와 오프셋 접기는 이미 MIR 경로에 있다(`mir_bc.locate`, `mir_lower`의 `p.*.f`
  접기, `mir_opt.forwardAddrs`). bc_gen 쪽 같은 최적화는 트리 경로를 지울 때 함께 사라진다.

wasm32 덮기(2026-12-18)

- 원인: `mir_lower.isScalar` · `isValue` · `isZeroUnion` 등이 포인터, borrow, 함수 포인터를 `size() == 8`일 때만 받았다.
  그래서 wasm32에서 함수의 약 75%가 트리로 물러났다(fmt 894개 중 675개). 판정을 `isWord`(8 또는 `bc_emit.ptr_bytes`)로
  바꿨다. 방출은 이미 타입 크기를 따랐다(`const_32`, `push_load` · `push_store`의 크기, `PtrSlot.ptr_hi`를 아는
  `mark_stack_ptr_bytes`).
- 더 고친 것은 둘이다.
  - `mir_bc.locate`의 `deref`가 레지스터 위 절반(오프셋 4)의 포인터 필드를 지역 변수의 주소를 거쳐
    읽는다(`Mix{n i32, p Ptr}`의 `m.p.*`, 전에는 `error.Unexpected`).
  - 포인터 → 정수 `zext`(`@unsafeCast(int, self)`, `as[int] p`)를 받는다(`widenBits`).
- 드러난 결함 N-99: `child != none`(`Ptr[void]`)의 비교가 64비트 `cmp`였다. 호스트 함수(`@scope_first`)는 4바이트만
  쓴다(그 밖에 `const_32`도 32비트만 씀). 그래서 위 절반의 쓰레기 때문에 null이 null이 아니었다.
  `memory/move_scope.cy`가 MIR에서만 실패한 것은, 트리로 만든 `Scope.cancel_all`의 프레임이 MIR 호출자에서 다른 자리에
  놓였기 때문이다. 다음처럼 고쳤다.
  - `pushCmp`의 포인터 · 함수 포인터 · enum 분기는 8바이트 미만이면 양쪽을 `zext`한다.
  - `bc_emit.push_is_zero`는 8바이트 미만 값을 넓혀 검사한다.
  - VM `UnwrapNZ` · `ReleaseOpt`는 `uintptr_t`로 본다.
  - `@unsafeCast(int, p)`는 borrow뿐 아니라 `Ptr[T]` · `^T`도 `zext`한다. 전에는 4 → 8 `bitcast`라 위 절반이 따라왔다.
- Fable 리뷰: 새 결함은 없다. 위 절반에 `0xDEADBEEF`를 넣는 오염 VM(`LOAD_32` · `CONST_32` · 좁은 호스트 반환)으로 MIR ·
  트리 behavior가 모두 통과해, 다른 소비자가 없음을 확인했다. 놓친 `ReleaseOpt`(임베더가 `?^T`를 4바이트로 돌려줄 때만
  닿음)와 `@unsafeCast`의 좁은 조건, 원인 서술의 오류(`const_16`)를 반영했다.
- 결과: wasm에서 `src/test` · `examples` 전체의 대체 함수는 2개다(네이티브와 같은 `call_large_struct_frame.cy`).
  네이티브 바이트코드는 예제 67개의 정규화 덤프가 HEAD와 같다. 시험은 네이티브 `task test`와, wasm MIR · `-Dmir=false`
  모두의 behavior · cli · lib · trace가 통과했다. `functions/call_dest_address.cy`를 wasm에서도 돌린다.
- 찾는 법(다음에 또 쓸 것): 함수 하나만 MIR로 바꿔 깨지는 함수를 이분 탐색했다(`genFuncBlock`에 임시 카운터). 그다음
  Debug wasm의 `vm.c` `TRACE_DUMP_OPS`와 레지스터 값 출력으로 실행을 따라갔다.

1단계 마감 M1 ~ M3(2026-12-18)

- M1 `ffc30e99`: 코드 생성 드라이버를 `src/codegen.zig`로(함수마다 `mir_bc` 먼저, 못 하면 `bc_gen`), 인라인 정책을
  `src/inline_policy.zig`로(`can_inline` · 비용 세기 · 한도 상수 · `stmts_end_in_never`) 옮겼다. MIR 파일은
  `bc_gen.zig`를 import하지 않는다. 트리 전용으로 남긴 것은 `InlineCtx`, `CancelSite`(`chunk.zig`가 들고 있음),
  `inline_cost_fits` · `keep_chain`이다. 뒤의 둘 대신 MIR은 `mir_lower.inlineCost`와 자기 `keep` 판정을 쓴다.
- M2 `75ee2136`: 트리의 레지스터 할당 층을 `bc_emit.zig`에서 `bc_gen.zig` 끝으로 옮겼다. `Cstr` · `selectReg` ·
  `pop_temp_value` · `pop_regs` · `reserve_reg` · `beginCall` · `endCall` · `Block` · `popLoopBlock` · `mainEnd` 등
  18개, 약 330줄이다. `bc_emit.zig`는 1,818 → 1,491줄이 되었다.
  - 고른 방법: `bc_emit` 선언마다 사용처를 셌다. 다른 파일이 쓰거나 공용 선언이 쓰는 것은 공용으로 닫고(closure)
    나머지만 옮겼다.
  - `GenValue`는 공용 함수(`genConstInt` 등)의 서명에 있어 남겼다.
- M3 `6bb25865`: MIR 주석이 트리 함수를 명세로 가리키던 약 130곳을 규칙 자체로 바꾸거나 결정
  문서(`project_eval_order.md` 등)를 가리키게 했다. 대부분은 이미 규칙을 적은 문장의 출처 괄호라 지웠다. 남은 `bc_gen`
  언급은 "덮지 못한 함수는 트리로" 뿐이다.
- 확인: 세 커밋 모두 예제 67개의 정규화 바이트코드가 같다. Debug · ReleaseSafe · `-Dmir=false`로 빌드했다. `task verify`
  17단계가 통과했다.
- Fable 리뷰: 동작 변화는 없다(`-Dmir=false` · `-Dno-inline` 덤프 134쌍도 같음). 반영한 것은 다음과 같다.
  - `Block`은 `emit.pushBlock` · `popBlock`과 `get_uniq_ptr_layout`이 쓰는 공용 타입이라 `bc_emit.zig`로 되돌렸다.
    사용처 계산이 `c.blocks`를 거치는 쓰임을 보지 못했다.
  - 인라인 자리 규칙은 `inline_policy`가 아니라 `mir_lower.inlineCost`에 있다고 주석을 바로잡았다.
  - `CALL_ARG_START`(`vm.h`)를 근거로 주석에 적고, 'main block' 로그를 `codegen`으로 옮겼다.
- M5 때 지울 것으로 적어 둔 것: `chunk.zig`의 `cancel_sites` · `inline_ctx`, `emit.local_slot`의 `inline_local_base` ·
  `.addr_of`, `InlineCount.pinned` · `bc_param_pinned`, 트리를 가리키는 남은 주석(`ir.zig` · `chunk.zig` · 시험 주석 ·
  `build.zig`).

1단계 마감 M4 첫 시도(2026-12-18, `ad5ec727`, `f313cf3d`로 되돌림)

- 'large operand before a call' 대체를 지웠다. 이것은 뒤 피연산자가 코드를 돌리는 호출일 때, 그 앞의 64레지스터 넘는
  자리를 임시 값으로 복사하는 경우다. 시험 `functions/call_large_struct_frame.cy`의 `go2` · `wrap_one`은 프레임이 트리와
  같았고, 코퍼스 대체가 64비트와 wasm32 모두 0이 됐다.
- Fable 리뷰가 회귀를 찾았다. `go2`는 임시 값이 파라미터와 합쳐져 칸 배치를 타지 않았을 뿐이다. 임시 값이 실제로 생기면
  프레임이 커진다(`Big` 3001레지스터로 `f2(b, c, b, one())` 24,025 대 트리 15,020). 한도 근처에서는 트리가 컴파일하는
  프로그램을 'too large'로 거부한다(`f4(b, b, b, b, one())`, 중첩 `init`). 실행 결과가 틀린 경우는 없었다. 원인은
  다섯이다.
  1. 호출 결과인 피연산자(`_6 = call one()`)가 `one`의 반환 칸 want를 먼저 받아서 바깥 호출의 인자 want를 못 받는다.
     `frameStart`는 그 지역 변수 때문에 프레임을 위로 올린다. 복사를 부르는 뒤 피연산자가 보통 호출이라 거의 늘 걸린다.
  2. 큰 값을 돌려주는 중첩 호출(`f2(b, idb(c), d, one())`)도 같은 이유로 바깥 인자 칸에 놓이지 않는다.
  3. 이미 옮겨 준(move) 임시 값은 `storage_dead`가 호출 뒤에 있다. 그래서 저장소 기준으로는 살아 있어 `frameStart`를
     막는다.
  4. 중첩 `init`의 안쪽 값이 바깥 필드 자리에 만들어지지 않는다.
  5. managed 필드가 있는 큰 구조체에서는 sema의 `_seq := @copy(a)`에 `lowerArgs`가 복사를 또 더한다.
- 리뷰의 시제품은 1 · 2를 트리와 같게 만든다(`Want.dest`: 인자 want가 앞선 반환 칸 want를 덮고, `frameStart`가
  목적지에서 시작). M4는 1 ~ 5를 고친 뒤에 대체를 지운다. 그리고 같은 자리 두 번, 호출 뒤 사용, 중첩 `init`을 한도 근처
  크기로 시험에 더한다.
- M4b 조사도 같이 했다(`mir_lower`의 `error.MirUnsupported` 111곳, `mir_bc`에는 없음). 사용자 프로그램이 닿는 계열은
  다섯이다. 나머지는 sema가 막거나 반례가 없다. 재현 파일은 리뷰 작업 폴더(`review_m4/t2`)에 있었다.
  - B1: `never` 식(`p.x = panic()`, `P{y=panic()}`, `^panic()`, `for 0..panic()`, `if panic():`, `never` 파라미터,
    `yield panic()`).
  - B2: 크기 0 값(크기 0 전역 변수 읽기, `^e`, 캡처).
  - B3: 크기 0 `cunion`.
  - B4: `switch` fallthrough. 마지막 case가 fallthrough인 것과 fallthrough 뒤의 `else`다. 대체한 트리가 컴파일러 panic을
    낸다('access of union field 'jumpToEndPc' while field 'pc' is active').
  - B5: `cunion` · 부분 벡터의 `==`(트리도 거부).

1단계 마감 M4 둘째 시도(2026-12-18)

- `2f05d0ad`: 리뷰가 찾은 원인 다섯을 고치고 대체를 지웠다.
  - 호출 결과인 인자는 뒤 호출의 칸을 받고, 앞 호출의 프레임이 거기서 시작한다(`Want.dest`).
  - 호출 뒤에 값이 필요 없고 호출이 읽지 않는 지역 변수는 `frameStart`가 프레임이 덮게 둔다(`deadAtCall`).
  - 호출로 옮겨 준 임시 값은 호출 바로 뒤에 끝난다(`endMovedTemps`).
  - 64레지스터 넘는 구조체 리터럴은 새 지역 변수의 필드에 바로 만든다(`lowerFieldsInto`).
  - `_seq` 지역 변수는 다시 복사하지 않는다(`DeclareLocal.seq`).
- 재리뷰(Fable)가 셋을 찾았다. 사용자 지역 변수의 칸 배치 회귀(늦게 시작해 호출을 가로지르는 지역 변수가 프레임 안에
  놓임), 리터럴 패딩이 0이 아닌 것, 루프 안의 리터럴이다. `5aac719c`와 뒤 커밋에서 다음처럼 바꿨다.
  - 늦은 지역 변수가 있으면 그보다 먼저 시작한 lead만 칸을 포기하고, `Want.dest`는 앞 호출의 반환 칸으로 돌아간다.
  - 리터럴은 패딩 없는 타입만 필드별로 만들고, 먼저 `undef`를 쓴다.
  - 인라인 한도에 파라미터 크기를 센다.
  - 생성 중에 한도를 넘으면 트리로 간다(M4c).
- 결과: 리뷰의 재현 약 90개가 출력이 트리와 같고 프레임이 트리 이하다(7개 함수는 트리로 대체). 예제 정규화 바이트코드는
  기준선 대비 -7,379 명령이고, 늘어난 파일은 없다. 시험은 `functions/call_large_operand_frame.cy`다.

1단계 마감 M4c · M4b(2026-12-19)

- M4c `58d8e79c`와 뒤 커밋: 알려진 꼴에서 프레임 한도 대체를 0으로 만들었다. 바꾼 것은 세 가지다.
  1. coalesce 분석(`mir_coalesce.Input.across_calls`)이 저장소가 호출을 가로지르는 지역 변수도 덮는다. 값만 읽고 끝난
     포인터 임시 값(`&global`, `o.?`의 `unwrap_addr`)은 `storage_dead`가 호출 뒤라 `frameStart`가 덮지 못했는데, 이것이
     풀렸다.
  2. 인자 lead가 호출의 프레임 바닥을 정한 뒤에 시작하는 지역 변수는, 아직 놓이지 않은 인자의 칸을
     피한다(`PendingSlot`). 목적지 lead가 정한 프레임은 예약하지 않는다. 오래 사는 변수라 일찍 정해져서 사이의 큰 지역
     변수를 위로 밀었기 때문이다.
  3. 배정 정책 넷을 차례로 시도하고, 프레임이 넘칠 때만 다음으로 간다(`mir_bc.policies`, `Snapshot`으로 되돌림).
     정책마다 받는 꼴이 다르기 때문이다.
     - `pending_wants`: 다른 호출의 lead도 예약 칸을 피한다. 예제 명령이 가장 적어 첫째로 둔다.
     - `uncovered_needed`: 늦게 시작해 호출을 가로지르는 주소 잡힌 지역 변수(분석 밖)가 있으면 그 호출이 칸을 포기한다.
       `addressed` 꼴을 받지만, 늘 켜면 리뷰의 한계 근처 시험 1건이 'too large'가 됐다.
- 리뷰(Fable): 실행 결과 차이는 0이다(무작위 약 5,800개). 예약과 주소 잡힌 지역 변수 규칙의 회귀(부모가 받던 프로그램이
  'too large')를 찾았다.
  - 반영한 뒤 한계 근처 1,506개에서, 부모가 받은 것은 모두 받고 84건을 더 받는다.
  - 무작위(pad 1000) 1,200함수에서 프레임 합계는 -12 ~ -14%, 명령은 -4%다. 커진 함수는 17개다(최대 +2,010, 큰 값 인자
    호출 사이의 큰 지역 변수).
  - 시험 · 코퍼스 · 리뷰 재현에서 'frame too large' 대체는 트리도 거부하는 것만 남는다(`frame_too_large_error.cy`,
    `review_m4d`의 `e1` · `g1`).
  - 예제 정규화 바이트코드는 -8,204 명령이다. 생성기와 차등 스크립트는 리뷰 폴더 `review_m4e/fz`에 있다.
- M4b: 사용자 프로그램이 닿는 `error.MirUnsupported` 계열 B1 ~ B5를 처리했다.
  - B1 `never` 식: 값 자리의 `panic()`(필드 쓰기, 리터럴 필드, `^`, range 경계, `if` · `while` 조건, `never` 파라미터,
    보간)은 호출을 내리고 뒤 코드에는 0 값을 준다(`isNeverCall` · `lowerNeverAs` · `lowerUntilNever`). 시험은
    `functions/call_never_operands.cy`다.
  - B2 · B3 크기 0 값: 크기 0 전역 변수 읽기, `^e`, 캡처, 크기 0 `cunion`을 덮는다(`isVoid`). 시험은
    `functions/call_empty_reads.cy`다.
  - B4 몸체 없는 마지막 case, `else` 앞의 몸체 없는 case: sema 오류 'A `case` without a body falls through to the next
    one, but no `case` follows it.'가 난다(트리는 컴파일러 panic이었다).
  - B5 `cunion` · `[..N]T`의 `==`: sema 오류 '`U` has no `==` operator.'가 난다(트리는 코드 생성에서 'Unsupported
    comparison').
  - 리뷰(Fable): 재시도 루프에는 결함이 없다. 모든 함수를 강제로 되돌려 다시 생성한 빌드로 전체 시험이 통과했다.
    - M4b 결함 하나를 고쳤다. `^P{x=1, y=panic()}`이 컴파일러 crash를 냈다(lift가 `init_zero`에 box를 얹음).
    - 시험을 더했다. `call_never_operands.cy`에는 `^` 아래의 리터럴을, `call_frame_policy_1.cy` · `_2.cy`에는 재시도
      경로를 실제로 타는 생성 프로그램을 넣었다(첫 정책이면 `t1`이 넘침, 결과는 트리와 같음).
    - 리뷰가 남긴 것은 둘이다. N-100은 `[40]int` 크기에서도 정책에 따라 난다. 구조체 안 `cunion` 필드의 `==`는 아직
      'Unsupported: U'다(B5와 문구가 다름, 부모와 같음).
- M4b 감사(2026-12-19): 남은 112곳을 줄 범위 넷으로 나눠, 서브에이전트가 분기마다 닿는 프로그램을 만들거나 막는 sema
  검사를 찾았다. 코퍼스(시험 · 예제 · std · 문서 · tars-agent의 `.cy` 1,787개)는 계측 빌드로 훑었다. trace가 있는 빌드와
  없는 빌드에서 각각 돌렸다.
  - 닿은 것(모두 덮고 시험을 더함):
    - cstruct 리터럴이 생략한 `#[extern] fn` 필드의 0(`func_ptr` 상수). `docs/gen-docs.cy`의 `main`이 이 때문에 트리로
      갔다.
    - `&[..N]T` → `Ptr[T]`: sema가 포인터에 `add`를 만들었다. 이제 `sema_ptr_index`처럼 정수로 더한다.
    - 호출이 아닌 `never` 값: `never` 파라미터 · 필드 · case payload, `Ptr[never]`의 `p.*`, `x := panic()`,
      `keep(panic())`의 `T = never`. `lowerNever`가 호출은 내리고, 자리 읽기는 크기 0 읽기로 한다(`lowerVoid`, 포인터의
      검사는 남음: `c.!a`). `a == panic()`, `a < panic()`, `panic() == panic()`도 덮는다(트리는 컴파일 오류였음).
    - 크기 0 값: `^[0]int{}` · `^f()`(`void`)와 그런 값을 잡은 closure, cunion의 크기 0 · `never` case(상자 포함),
      생략된 `[0]T` 필드의 `init_zero`.
    - trace 없는 빌드(ReleaseSafe 등 배포 모드)에서만 닿는 것: 모든 case가 return하는 망라 `switch`로 끝나는 함수다.
      sema가 `ret`도 `trap`도 붙이지 않아(`trap`은 trace 빌드만) 'end of body'로 조용히 트리로 갔다. 내장 `panic_oob` ·
      `panic_unwrap_error`까지 모든 프로그램에서 그랬다. 이제 MIR이 `unreachable_`(trap)로 끝낸다. 인라인 본문 끝도
      같다.
  - 닿지만 트리도 실패하는 기존 결함(n85): 람다 안에서 잡은 지역 변수에 대입하는 것(`setCaptured`,
    'error.Unsupported')과 잡은 `^T`의 `&`('TODO: captured')다. 고치거나 sema 오류로 바꾸는 일은 M5 전에 따로 한다. →
    2026-12-19 sema 오류로 닫았다(N-85). 람다가 가진 참조나 borrow 사본에 대입하거나 그 변수를 빌리면 컴파일 오류다.
    `setCaptured` IR은 삭제했다. 캡처 값은 이제 람다 안에서 정말 바뀌지 않는다(`mir_lower.isPlacePath`의 전제).
  - 나머지 약 95곳은 sema가 막는다(분기마다 막는 검사의 위치를 보고서에 적음). `error.Unexpected`로 바꾸는 일은 M5에서
    대체를 지울 때 함께 한다. 지금은 `mir_lower`의 오류 집합이 할당 오류뿐이라, 바꾸면 잘못 가른 분기가 트리 대체 대신
    컴파일 실패가 된다.
  - 리뷰(Fable)의 지적은 다음과 같다.
    - 높음 1: `^U.e([0]int{})`이 컴파일러 crash를 냈다. `initFields`가 피연산자 없는 cunion을 받지 못했다. 고쳤다.
    - 중간 1: 본문이 never로 끝나는 함수(`fn mk() -> M: panic(..)`)를 인라인하면 호출 뒤 블록이 entry에서 닿지 않는다.
      기존 결함이고, trace 빌드에서 MIR 검증이 panic한다. 이제 그런 함수는 인라인하지
      않는다(`inline_policy.check_inline`, 트리와 공용). `lowerIf` · `lowerForRange`는 조건이나 범위 뒤에 블록이 없으면
      멈춘다.
    - 낮음: `a < panic()`, `panic() == panic()`, void 자리의 never 값을 고쳤다.
    - 남은 것: `switch`의 대상이 `never`면 트리와 MIR 모두 실패한다.
  - 감사가 본 MIR 밖의 결함은 다음과 같다(등록부 N-101 ~ N-103).
    - `Dyn[T]` 값 파라미터 · 반환 · 지역 변수가 sema를 지나 'TODO: Dyn' panic을 낸다.
    - `fn f(x Any)`를 `f(3)`로 부르면 'Expected .generic_trait, found .generic.' panic이 난다.
    - `float(panic())`은 'unsupported', `i32(panic())`은 'Unsupported: never' 문구를 낸다.
    - `s == panic()`(`str`)이 `@eq` 인자 오류가 된다.
    - 구조체 안 `cunion` 필드의 `==`는 sema의 'Unsupported: U'다.

1단계 마감 M5 트리 삭제(2026-12-20)

- 지운 것은 다음과 같다.
  - `src/bc_gen.zig`, `build.zig`의 `-Dmir` 옵션과 `cy.UseMir`, `verify.sh` 17단계
  - `behavior_test.zig`의 `test_config.mir` 조건 둘(`call_dest_address.cy` · `call_never_both_sides.cy`는 이제 모든
    빌드)
  - `chunk.zig`의 `cancel_sites` · `cancel_replay` · `cancel_replay_last` · `cancel_replay_keeps` · `inline_ctx` ·
    `inline_local_base` · `cold_depth` · `blockJumpStack`과 `patchBreaks` · `patchForBlockJumps` · `patchJumpToCurPc` ·
    `patchJumpCondToCurPc`
  - `emit.LocalSlot.kind`(`.addr_of`) · `local_slot`, `InlineCount.pinned` · `ir.FuncBlock.bc_param_pinned`, 트리를
    가리키는 주석
- 대체 자리 둘은 컴파일 오류로 바꿨다.
  - `mir_lower.reportUnsupported`: 가장 안쪽의 실패 노드(`fail_node`)와, 무엇이 실패했는지(`fail` · `fail_type`)를
    알린다.
  - `mir_bc.reportFrameTooLarge`: 넘친 자리(`Gen.too_large`)에 보고하고, 인라인된 다른 청크의 노드면 함수 위치에
    보고한다. 문구는 `emit.frame_too_large_msg`로 트리 · `reserve_reg_at`과 공용이다.
  - `mir_lower`의 112곳을 하나씩 `error.Unexpected`로 바꾸지는 않았다. 오류 이름만 바뀌고 위치와 사유를 잃기 때문이다.
    지금은 내부 오류 문구에 분기 이름과 타입이 남는다.
- 감사의 빈틈: `lowerFuncBlock`의 `func.type` 분기가 `.extern_`(몸체가 있는 `#[extern] fn`)을 `-v` 출력 없이 `false`로
  돌려 트리로 보냈다. 감사는 `-v`의 'stays on the tree IR'로 셌기 때문에 놓쳤다. `types/cstruct_fn_field_zero.cy` ·
  `ffi/ffi.cy` · lib 시험이 'Internal error: no bytecode for the function'으로 드러냈다. 이제 `.func` 몸체로 내린다.
- 확인: `task test`가 통과했다(behavior 1,633). 코퍼스 1,800개(`src` · `examples` · `docs` · tars-agent · cyber.nvim의
  `.cy`)를 Debug와 ReleaseSafe(trace 없음) 빌드의 `cyber compile`로 훑었다. 내부 오류는 0이다. 'too large'는 그것을
  기대하는 시험 `functions/frame_too_large_error.cy` 하나다(나머지 둘은 sema의 타입 크기 오류).
- `task verify` 16단계가 통과했다(`8086228f`). 기본 모델 서브에이전트가 리뷰했고(Fable은 한도) 회귀는 없다. `.extern_`
  몸체는 콜백 · 구조체 · 여러 스칼라 파라미터에서 트리와 출력이 같다.
  - 반영한 것: 템플릿 인스턴스는 쓰는 청크에서 생성된다. 그래서 `reportFrameTooLarge`의 `n.src() == c.id`에 걸려 함수
    선언에 보고됐다. 이제 함수 노드의 소스와 비교한다(시험 `modules/frame_too_large_template_error.cy`). 낡은
    문서(INDEX, N-67 · N-96 닫힘)도 고쳤다.
  - `reportUnsupported`는 다른 소스의 노드를 받아도 `addReport`가 `node.src()`로 소스를 골라 안전하다.
  - 리뷰가 본 기존 결함(트리 때부터): N-104 몸체 있는 `#[extern]` 함수의 직접 호출, N-105 void 반환 extern 몸체의 TinyCC
    C 오류.
