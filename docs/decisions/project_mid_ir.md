# 중간 IR(MIR) 한 층: MLIR이 아니라 소유권을 아는 CFG IR

작성일 2026-12-14. 상태: 진행 중(0단계). 사용자(2026-12-14): "Mojo처럼 MLIR로"가 아니라 "Swift · Rust처럼 소유권을
아는 중간 IR 한 층"이 장기 방향이다. 작업 계획과 단계별 기록은 `docs/specs/2026-12-14-mid-ir-plan.md`. 같은 날 사용자가
시작을 지시했다.

## 질문

Mojo처럼 멀티레벨 IR(MLIR)을 두는 것이 장기적으로 맞는 방향인가.

## 결론

- MLIR 프레임워크는 쓰지 않는다. MLIR의 동기는 서로 다른 하드웨어(CPU · GPU · 가속기)와 추상 수준이 다른 연산(텐서, 루프,
  벡터)을 한 IR에 섞어 조금씩 내리는 것이다. Cyber에는 그 동기가 없다. C++ · LLVM 의존은 작은 런타임 · 빠른 시작
  (`project_direction.md`)과 정면으로 부딪히고, LLVM 백엔드는 이미 닫았다.
- 대신 지금의 트리 IR과 바이트코드 사이에 중간 IR 한 층을 둔다. 기본 블록과 분기로 된 CFG, 중첩 식이 없는 3-주소 꼴,
  place(지역 + 필드 · 원소 · deref 경로) 단위의 move · copy · borrow, 명시적 retain · release · drop을 가진다. 선례는 Rust MIR
  (2016, NLL 2018)과 Swift SIL의 ownership SSA(OSSA)다. 둘 다 소유권 · ARC를 IR 패스로 다룬다.
- 이름은 MIR, 코드 이름도 `mir`다(사용자, 2026-12-14). Rust MIR, V. Makarov의 MIR 프로젝트와 겹치지만 내부 이름이라
  문제 삼지 않는다.

## 근거: 한 층이 없어서 생긴 증상

`src/ir.zig` 머리 주석은 "IR이 타입 검사 · 수명 · ARC · 소멸자를 맡고 코드 생성은 단순 번역"을 목표로 적는다. 실제로는 IR이
sema 안에서 한 번에 만들어지는 트리라, 흐름에 민감한 분석과 최적화가 그 앞뒤로 흩어졌다.

1. 흐름 분석을 sema의 전진 패스 한 번 안에서 손으로 한다.
   - 갈래 안 이동(`project_last_use.md` E): `Chunk.branch_moves`에 쌓고, 갈래가 끝나면 되돌리고, `joinBranchMoves`로 합친 뒤,
     `spliceBranchEnd`로 갈래 끝에 소멸을 잇는다. 리뷰에서 cancel pad의 지역 상태가 어긋난 panic이 나왔다.
   - 루프 back-edge의 빌림(`project_borrow_model.md` N-46): 고정점까지 다시 검사하는 안을 "sema가 IR을 내므로 되풀이할 수
     없다"는 이유로 버리고 거부 규칙을 택했다. 그 규칙은 소스 텍스트의 이름 세기(`countNames`는 `src/sema_stmt.zig`,
     `codeText`는 `src/sema_borrow.zig`), 다음 줄이 `break`인지 보는 텍스트 판정(`followedByBreak`)에 기댄다. 2026-12-14에는 루프 주인 읽기의
     텍스트 검사를 리뷰가 우회해 되돌렸다(`3f1375ab`).
   - `deepRef`에 IR 꼴을 하나씩 더하는 방식은 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). `HANDOFF.md` "피할 접근"이
     "지역 흐름이 너무 많아 꼴 대조로는 닫히지 않는다"고 적는다.
   - IR 위 역방향 활성 분석은 기각됐다(`project_last_use.md` A). 그 분석을 돌릴 CFG가 없다.
   - 등록부 `docs/study/10-findings-register.md` 6절 N-1 ~ N-61 가운데 30건이 분류 칸에 건전성 구멍 · use-after-free로 적혀 있다
     (2026-12-14에 센 값). 대부분 빌림 · 별칭 검사의 흐름 구멍이다.
2. 최적화를 코드 생성기가 한다. `bc_gen`(4,507줄)이 인라인(`can_inline`, `inline_cost_fits`, `project_bc_inline.md`),
   레코드 오프셋 접기(`fold_rec_offset`), 레지스터 필드(`project_bc_register_fields.md`)를 맡는다. 다른 소비자(미리 컴파일한
   바이트코드의 빌드 때 최적화 `project_precompiled_bytecode.md`, JIT `project_jit_gate.md`)가 생기면 다시 구현해야 한다.
3. sema의 빌림 · 별칭 코드가 빠르게 커진다. 2026-12-09 → 12-14 사이 `sema_alias.zig` 1,179 → 2,533줄, `sema_borrow.zig`
   1,543 → 2,130줄.

## 선택지

| 안 | 장점 | 단점 | 판단 |
| --- | --- | --- | --- |
| A. 현상 유지 | 단계가 적어 시작이 빠르다 | 흐름 분석마다 sema에 임시 장치와 텍스트 판정이 는다. 최적화가 bc_gen에 묶인다 | 기각 |
| B. 중간 IR 한 층(MIR · SIL 꼴) | 이동 · 초기화 · 빌림 · drop을 CFG 위 데이터 흐름(루프 고정점 포함)으로. 최적화를 백엔드와 분리 | 함수마다 lowering 비용. sema의 이동 · 빌림 로직을 옮기는 큰 작업 | 채택 |
| C. MLIR 채택 | dialect · 패스 관리 · 검증기 · LLVM 경로 | C++ · LLVM 의존, 시작 시간, 없는 동기 | 기각 |
| D. MLIR 개념을 Zig로(확장 가능한 dialect식 IR) | 도메인 dialect 여지 | 쓸 곳 없는 일반성. 원칙 4(작게 시작) 위반 | 기각 |

## 결정 항목

1. 트리 IR은 남긴다. sema가 타입 · 심볼 · 진단과 함께 만드는 지금의 IR(Rust의 THIR 자리)이고, MIR은 그 다음 단계로 내린다.
   AST에서 MIR로 바로 가지 않는다.
2. MIR은 SSA가 아니라 place 기반이다. 빌림 검사가 place 단위이고, 바이트코드가 레지스터 슬롯 기반이라 거의 1:1로 내려간다.
3. 의미를 바꾸지 않는 이주부터 한다. 1 · 2단계(MIR 경유 코드 생성, 최적화 이전)는 언어 의미 · 진단을 바꾸지 않는다. 이동 ·
   빌림 검사의 이전(3 · 4단계)은 기존 검사와 나란히 돌려(shadow) 진단 차이를 본 뒤 바꾼다.
4. 시작 비용은 일급 지표다. 단계마다 `use os` + `print(1)`과 `cyber compile` 큰 예제의 컴파일 시간을 재고, 예산을 넘으면
   그 단계를 기본으로 켜지 않는다(예산은 계획 문서). 1단계의 예산은 2026-12-18에 startup +10%로 조정했다(아래 "진행").
5. 바이트코드 · VM 불변식은 그대로다. 역방향 `JUMP`와 `CALL`의 검사점(interrupt · fuel), 정수 overflow panic, 스택 트레이스 ·
   `inline_sites`, cancel pad, 평가 순서(`project_eval_order.md`), 컴파일러 한계(`project_compiler_limits.md`).
6. 컴파일 타임 실행(`cte.zig`)은 AST를 직접 평가하므로 범위 밖이다. LSP는 `skip_codegen`으로 sema만 돌리므로, 검사가 MIR로
   옮겨 가는 3 · 4단계에서는 `skip_codegen`도 MIR lowering과 검사를 돌려야 한다.

## 관련

- 작업 계획: `docs/specs/2026-12-14-mid-ir-plan.md`
- 같은 날의 검토: `project_jit_gate.md`(JIT는 관문 항목), `project_general_purpose.md`(범용화에 필요한 것)
- 빌림 · 이동: `project_borrow_model.md`, `project_last_use.md`, `project_alias_exclusivity.md`, `project_partial_move.md`
- 코드 생성 최적화: `project_bc_inline.md`, `project_bc_register_fields.md`
- 소비자 후보: `project_precompiled_bytecode.md`, `project_jit_gate.md`

## 진행

- 0단계(2026-12-14): 기준선 측정, `bc_gen.zig`를 방출기 `bc_emit.zig`와 트리 순회로 분리(생성 코드 같음), 정규화 덤프
  `src/tools/bc_norm.py`, MIR 모델 · 출력기 · 검증기 `src/mir.zig`. 기록은 계획 문서 8절.
- 1단계 시작(2026-12-14): `-Dmir`(`cy.UseMir`) 뒤에 `src/mir_lower.zig`(트리 IR → MIR) · `src/mir_bc.zig`(MIR → 바이트코드).
  함수마다 MIR을 먼저 시도하고, 덮지 못하면 그 함수만 트리 경로로 생성한다. 첫 범위는 스칼라만 쓰는 함수(제어 흐름, 직접
  호출, cancel pad)이고, 트리 경로가 인라인할 호출이 있는 함수는 2단계(MIR 인라인)까지 트리 경로에 남긴다. 레지스터는
  저장소 수명(`storage_live` · `storage_dead`)의 간섭으로 배정한다. 기록은 계획 문서 8절 "1단계".
- 2단계(2026-12-17): lowering 중 인라인, 레지스터 합치기(`src/mir_coalesce.zig`, 값 활성 · Chaitin 간섭 · union-find), 호출 칸
  배치(인자 · 목적지를 프레임 칸에 바로), 주소 전달(`src/mir_opt.zig`, `p = &x`면 `p.*.f`를 `x.f`로). 복사 전파는 MIR을 고쳐 쓰지
  않고 배정에서 한다(저장소 수명 표시를 그대로 둠). 본문 시간은 모두 1단계보다 낫고 트리 대비 ±3% 안이거나 빠르다. `cyber
  compile`은 1단계 대비 +9 ~ +14%로 아직 예산(5%) 밖이다. 기록은 계획 문서 8절 "둘째 조각" 이후.
- 기본 전환(2026-12-18): 컴파일 시간을 트리 대비 5% 안에 넣는 것은 미세 최적화로 닿지 않았다(startup +9%, `cyber compile` 큰 예제
  +26 ~ +37%, 더 든 시간이 내리기 · 배정 · 방출에 고루 퍼짐). 사용자 결정으로 1단계 예산을 startup +10% 이하로 바꾸고 `-Dmir`를
  기본으로 켰다. 근거는 본문 시간 이득(for −9%, heap −10%, 나머지 ±3%)과 두 경로를 함께 유지하는 비용이다. 트리 경로는
  `-Dmir=false`로 남는다. wasm32에서는 4바이트 포인터 · 빌림 때문에 함수의 약 75%가 아직 트리로 물러나므로, 트리 경로는 MIR이
  32비트 값을 덮은 뒤에 지운다(네이티브에서 물러나는 함수는 코퍼스 전체에 둘). 기록은 계획 문서 8절 "기본 전환".
- wasm32 덮기(2026-12-18): 포인터 · 빌림 · 함수 포인터 · zero-union 옵션의 "한 칸" 판정을 8바이트에서 "8 또는 `ptr_bytes`"로
  넓혔다(`mir_lower.isWord`). 4바이트 값은 레지스터의 아래 절반이고 위 절반은 지우지 않는다. 읽는 명령은 트리처럼 타입 크기를
  따른다. 위 절반에 놓인 포인터 필드의 `p.*`는 지역 주소로 읽고(`mir_bc.locate`), 포인터 → 정수 `zext`를 받는다. 비교
  (`pushCmp`의 포인터 갈래) · `is_zero` · `unwrap_nz`가 위 절반까지 보던 결함(N-99)은 트리에도 있었고 MIR이 프레임을 다르게 놓아
  드러났다. 이제 wasm에서도 코퍼스 전체에서 두 함수만 트리로 남아(네이티브와 같음) 트리 경로를 지울 조건이 갖춰졌다.
  기록은 계획 문서 8절 "wasm32 덮기".
- 1단계 마감 마일스톤(2026-12-18, 사용자 지시): 두 단계 IR에 맞춘 리팩토링을 마일스톤으로 넣었다(계획 4절 M1 ~ M5). 공용 부분을
  먼저 꺼내고(드라이버 `codegen.zig`, `inline_policy.zig`, `bc_emit.zig`는 공용 방출만), MIR 주석이 트리를 명세로 삼지 않게 한 뒤,
  남은 대체를 덮고, MIR 기본 릴리스 한 번 뒤 트리를 지운다. 그러면 삭제는 `bc_gen.zig`와 옵션 · 시험 조건을 빼는 일이 된다.
  M1 ~ M3은 2026-12-18에 끝(바이트코드 변화 없음). M4 첫 시도는 프레임 회귀로 되돌렸다. 코퍼스 대체 0은 덮었다는
  증거가 못 된다(시험이 칸 배치를 타지 않았음): 대체를 지울 때는 그 갈래를 실제로 타는 입력으로 트리와 프레임을 비교한다.
- 프레임 한도 대체(2026-12-18): MIR 생성 중 프레임이 65535 레지스터를 넘으면 그 함수의 출력을 되돌리고 트리로 만든다
  (`mir_bc.Snapshot`). 칸 배치가 모든 꼴을 덮을 때까지 트리가 받는 프로그램을 MIR이 거부하지 않게 하는 안전망이다. M5(트리 삭제)
  전에 이 대체가 0이어야 한다(계획 M4c).
- M4c · M4b(2026-12-19): 알려진 꼴에서 프레임 한도 대체가 0이 됐다(트리도 거부하는 것만 남음). 칸 배치의 정책 넷은 서로 다른 꼴을
  받아서, 하나로 넘치면 다음 정책으로 다시 배정한다(`mir_bc.policies`). 트리가 없어도 같은 시도를 하므로 M5 뒤에도 남는다. M4b는
  닿는 계열 B1 ~ B5를 덮거나(never 식, 크기 0 값) sema 오류로 옮겼다(fallthrough, `cunion` · 부분 벡터 `==`). 기록은 계획 8절 끝.
- M5 트리 삭제(2026-12-20): MIR 기본 릴리스(0.5.12) 뒤 `bc_gen.zig`(2,874줄), `-Dmir` · `cy.UseMir`, verify 17단계, 시험의
  `test_config.mir` 조건, `chunk.zig`의 트리 상태(`cancel_sites` · `cancel_replay*` · `inline_ctx` · `inline_local_base` ·
  `blockJumpStack`과 점프 패치 함수), `InlineCount.pinned` · `bc_param_pinned`를 지웠다. 이제 코드 생성은 트리 IR → MIR →
  바이트코드 하나다. 트리로 물러나던 두 자리는 컴파일 오류가 된다. `mir_lower`가 받지 않는 꼴(`error.MirUnsupported`)은
  'Internal error: the code generator does not cover ...'로 가장 안쪽 노드에 보고하고(sema가 막는다고 본 갈래라 닿으면 컴파일러
  결함), 정책 넷이 모두 넘치는 프레임은 트리와 같은 'The function's locals and temporaries are too large...'를 넘친 지역의 위치에
  낸다. 지우면서 드러난 감사의 빈틈 하나: 몸체가 있는 `#[extern]` 함수(`Func.type == .extern_`)는 `lowerFuncBlock`이 `-v` 출력
  없이 트리로 보내 코퍼스 감사에 안 잡혔다. 이제 보통 함수 몸체로 내린다(C는 트램펄린으로 부름, `beginFunc` · `endFunc`가 공용).
  기록은 계획 8절 끝.
