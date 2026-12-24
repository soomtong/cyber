# 중간 IR(MIR) 한 층: MLIR이 아니라 소유권을 아는 CFG IR

작성일 2026-12-14. 상태: 진행 중(2026-12-20에 1단계 마감 M5 트리 삭제까지 끝남). 사용자(2026-12-14): "Mojo처럼 MLIR로"가
아니라 "Swift · Rust처럼 소유권을 아는 중간 IR 한 층"이 장기 방향이다. 같은 날 사용자가 시작을 지시했다. 작업 계획과
단계별 기록은 `docs/specs/2026-12-14-mid-ir-plan.md`에 있다.

## 질문

Mojo처럼 멀티레벨 IR(MLIR)을 두는 것이 장기적으로 맞는 방향인가.

## 결론

- MLIR 프레임워크는 쓰지 않는다. MLIR의 동기는 서로 다른 하드웨어(CPU · GPU · 가속기)와 추상 수준이 다른 연산(텐서,
  루프, 벡터)을 한 IR에 섞어 조금씩 내리는 것이다. Cyber에는 그 동기가 없다. C++와 LLVM에 의존하는 것은 작은 런타임과
  빠른 시작이라는 목표(`project_direction.md`)와 정면으로 부딪히고, LLVM 백엔드는 이미 닫았다.
- 대신 지금의 트리 IR과 바이트코드 사이에 중간 IR 한 층을 둔다. 이 IR은 기본 블록과 분기로 된 CFG이고, 중첩 식이 없는
  3-주소 꼴이다. move, copy, borrow는 place(지역 변수 + 필드 · 원소 · deref 경로) 단위로 나타내고, retain, release,
  drop은 명시적으로 적는다. 선례는 Rust MIR(2016, NLL 2018)과 Swift SIL의 ownership SSA(OSSA)다. 둘 다 ownership과 ARC를
  IR 패스로 다룬다.
- 이름은 MIR이고 코드 이름도 `mir`다(사용자, 2026-12-14). Rust MIR, V. Makarov의 MIR 프로젝트와 이름이 겹치지만 내부
  이름이라 문제 삼지 않는다.

## 근거: 한 층이 없어서 생긴 증상

`src/ir.zig` 머리 주석은 "IR이 타입 검사 · 수명 · ARC · 소멸자를 맡고 코드 생성은 단순 번역"을 목표로 적는다. 실제로는
IR이 sema 안에서 한 번에 만들어지는 트리다. 그래서 흐름에 민감한 분석과 최적화가 그 앞뒤로 흩어졌다.

1. 흐름 분석을 sema의 전진 패스 한 번 안에서 손으로 한다.
   - 분기 안의 move(`project_last_use.md` E)는 여러 단계를 손으로 잇는다. move를 `Chunk.branch_moves`에 쌓고, 분기가
     끝나면 되돌리고, `joinBranchMoves`로 합친 뒤, `spliceBranchEnd`로 분기 끝에 소멸을 잇는다. 리뷰에서는 cancel pad의
     지역 변수 상태가 어긋난 panic이 나왔다.
   - 루프 back-edge의 borrow(`project_borrow_model.md` N-46)는 고정점까지 다시 검사하는 안이 있었다. 이 안은 "sema가
     IR을 내므로 되풀이할 수 없다"는 이유로 버리고 거부 규칙을 택했다. 그 규칙은 소스 텍스트에서 이름을 세는
     것(`countNames`는 `src/sema_stmt.zig`, `codeText`는 `src/sema_borrow.zig`)과, 다음 줄이 `break`인지 텍스트로
     판정하는 것(`followedByBreak`)에 기댄다. 2026-12-14에는 루프 주인을 읽는지 텍스트로 보는 검사를 리뷰가 우회해서 그
     검사를 되돌렸다(`3f1375ab`).
   - `deepRef`에 IR 꼴을 하나씩 더하는 방식은 리뷰가 같은 계통의 구멍 13개를 더 찾았다(N-42). `HANDOFF.md` "피할 접근"은
     "지역 흐름이 너무 많아 꼴 대조로는 닫히지 않는다"고 적는다.
   - IR 위의 역방향 활성 분석은 기각됐다(`project_last_use.md` A). 그 분석을 돌릴 CFG가 없다.
   - 등록부 `docs/study/10-findings-register.md` 6절의 N-1 ~ N-61 가운데 30건이 분류 칸에 건전성 구멍이나
     use-after-free로 적혀 있다(2026-12-14에 센 값). 대부분 borrow · 별칭 검사가 흐름을 놓친 구멍이다.
2. 최적화를 코드 생성기가 한다. `bc_gen`(4,507줄)이 인라인(`can_inline`, `inline_cost_fits`, `project_bc_inline.md`),
   레코드 오프셋 접기(`fold_rec_offset`), 레지스터 필드(`project_bc_register_fields.md`)를 맡는다. 다른 소비자가 생기면
   이것을 다시 구현해야 한다. 후보는 미리 컴파일한 바이트코드의 빌드 때 최적화(`project_precompiled_bytecode.md`)와
   JIT(`project_jit_gate.md`)다.
3. sema의 borrow · 별칭 코드가 빠르게 커진다. 2026-12-09 → 12-14 사이에 `sema_alias.zig`는 1,179 → 2,533줄,
   `sema_borrow.zig`는 1,543 → 2,130줄이 됐다.

## 선택지

| 안 | 장점 | 단점 | 판단 |
| --- | --- | --- | --- |
| A. 현상 유지 | 단계가 적어 시작이 빠르다 | 흐름 분석마다 sema에 임시 장치와 텍스트 판정이 는다. 최적화가 bc_gen에 묶인다 | 기각 |
| B. 중간 IR 한 층(MIR · SIL 꼴) | move · 초기화 · borrow · drop을 CFG 위의 데이터 흐름(루프 고정점 포함)으로 다룬다. 최적화를 백엔드와 분리한다 | 함수마다 lowering 비용이 든다. sema의 move · borrow 로직을 옮기는 큰 작업이다 | 채택 |
| C. MLIR 채택 | dialect · 패스 관리 · 검증기 · LLVM 경로 | C++ · LLVM 의존, 시작 시간, 없는 동기 | 기각 |
| D. MLIR 개념을 Zig로(확장 가능한 dialect식 IR) | 도메인 dialect를 둘 여지 | 쓸 곳 없는 일반성. 원칙 4(작게 시작) 위반 | 기각 |

## 결정 항목

1. 트리 IR은 남긴다. 트리 IR은 sema가 타입 · 심볼 · 진단과 함께 만드는 지금의 IR이고, Rust의 THIR 자리에 해당한다. MIR은
   그 다음 단계로 내린다. AST에서 MIR로 바로 가지 않는다.
2. MIR은 SSA가 아니라 place 기반이다. borrow 검사가 place 단위이고, 바이트코드가 레지스터 슬롯 기반이라 거의 1:1로
   내려간다.
3. 의미를 바꾸지 않는 이주부터 한다. 1 · 2단계(MIR 경유 코드 생성, 최적화 이전)는 언어의 의미와 진단을 바꾸지 않는다.
   move · borrow 검사를 옮기는 3 · 4단계는 새 검사를 기존 검사와 나란히 돌려(shadow) 진단의 차이를 본 뒤 바꾼다.
4. 시작 비용은 일급 지표다. 단계마다 `use os` + `print(1)`과 `cyber compile` 큰 예제의 컴파일 시간을 잰다. 예산을 넘으면
   그 단계를 기본으로 켜지 않는다(예산은 계획 문서). 1단계의 예산은 2026-12-18에 startup +10%로 조정했다(아래 "진행").
5. 바이트코드와 VM의 불변식은 그대로 둔다.
   - 역방향 `JUMP`와 `CALL`의 검사점(interrupt · fuel)
   - 정수 overflow panic
   - 스택 트레이스와 `inline_sites`
   - cancel pad
   - 평가 순서(`project_eval_order.md`)
   - 컴파일러 한계(`project_compiler_limits.md`)
6. 컴파일 타임 실행(`cte.zig`)은 AST를 직접 평가하므로 범위 밖이다. LSP는 `skip_codegen`으로 sema만 돌린다. 그래서
   검사가 MIR로 옮겨 가는 3 · 4단계에서는 `skip_codegen`도 MIR lowering과 검사를 돌려야 한다.

## 관련

- 작업 계획: `docs/specs/2026-12-14-mid-ir-plan.md`
- 같은 날의 검토: `project_jit_gate.md`(JIT는 관문 항목), `project_general_purpose.md`(범용화에 필요한 것)
- borrow · move: `project_borrow_model.md`, `project_last_use.md`, `project_alias_exclusivity.md`,
  `project_partial_move.md`
- 코드 생성 최적화: `project_bc_inline.md`, `project_bc_register_fields.md`
- 소비자 후보: `project_precompiled_bytecode.md`, `project_jit_gate.md`

## 진행

- 0단계(2026-12-14): 기준선을 측정했다. `bc_gen.zig`를 방출기 `bc_emit.zig`와 트리 순회로 나누었고, 생성 코드는 같다.
  정규화 덤프 `src/tools/bc_norm.py`와, MIR 모델 · 출력기 · 검증기 `src/mir.zig`를 만들었다. 기록은 계획 문서 8절.
- 1단계 시작(2026-12-14): `-Dmir`(`cy.UseMir`) 뒤에 `src/mir_lower.zig`(트리 IR → MIR)와 `src/mir_bc.zig`(MIR →
  바이트코드)를 두었다. 함수마다 MIR을 먼저 시도하고, 덮지 못하면 그 함수만 트리 경로로 생성한다. 첫 범위는 스칼라만
  쓰는 함수(제어 흐름, 직접 호출, cancel pad)다. 트리 경로가 인라인할 호출이 있는 함수는 2단계(MIR 인라인)까지 트리
  경로에 남긴다. 레지스터는 저장소 lifetime(`storage_live` · `storage_dead`)의 간섭을 보고 배정한다. 기록은 계획 문서
  8절 "1단계".
- 2단계(2026-12-17): 다음 최적화를 넣었다.
  - lowering 중 인라인.
  - 레지스터 합치기(`src/mir_coalesce.zig`): 값 활성, Chaitin 간섭, union-find를 쓴다.
  - 호출 칸 배치: 인자와 목적지를 프레임 칸에 바로 둔다.
  - 주소 전달(`src/mir_opt.zig`): `p = &x`면 `p.*.f`를 `x.f`로 바꾼다.

  복사 전파는 MIR을 고쳐 쓰지 않고 배정에서 하므로 저장소 lifetime 표시는 그대로 둔다. 본문 시간은 모두 1단계보다 낫고,
  트리 대비 ±3% 안이거나 빠르다. `cyber compile`은 1단계 대비 +9 ~ +14%로 아직 예산(5%) 밖이다. 기록은 계획 문서 8절
  "둘째 조각" 이후.
- 기본 전환(2026-12-18): 컴파일 시간은 미세 최적화로 트리 대비 5% 안에 넣지 못했다. startup은 +9%, `cyber compile` 큰
  예제는 +26 ~ +37%였고, 더 든 시간은 내리기 · 배정 · 방출에 고루 퍼져 있었다. 사용자 결정으로 1단계 예산을 startup +10%
  이하로 바꾸고 `-Dmir`를 기본으로 켰다. 근거는 본문 시간의 이득(for −9%, heap −10%, 나머지 ±3%)과 두 경로를 함께
  유지하는 비용이다.
  - 트리 경로는 `-Dmir=false`로 남는다. wasm32에서는 4바이트 포인터와 borrow 때문에 함수의 약 75%가 아직 트리로
    물러난다. 그래서 트리 경로는 MIR이 32비트 값을 덮은 뒤에 지운다. 네이티브에서 물러나는 함수는 코퍼스 전체에 둘이다.
  - 기록은 계획 문서 8절 "기본 전환".
- wasm32 덮기(2026-12-18): 포인터, borrow, 함수 포인터, zero-union 옵션이 "한 칸"인지의 판정을 8바이트에서 "8 또는
  `ptr_bytes`"로 넓혔다(`mir_lower.isWord`).
  - 4바이트 값은 레지스터의 아래 절반이고, 위 절반은 지우지 않는다. 읽는 명령은 트리처럼 타입 크기를 따른다. 위 절반에
    놓인 포인터 필드의 `p.*`는 지역 변수의 주소로 읽고(`mir_bc.locate`), 포인터 → 정수 `zext`를 받는다.
  - 비교(`pushCmp`의 포인터 분기), `is_zero`, `unwrap_nz`가 위 절반까지 보던 결함(N-99)이 있었다. 트리에도 있던
    결함인데, MIR이 프레임을 다르게 놓아 드러났다.
  - 이제 wasm에서도 네이티브와 같이 코퍼스 전체에서 두 함수만 트리로 남는다. 트리 경로를 지울 조건이 갖춰졌다. 기록은
    계획 문서 8절 "wasm32 덮기".
- 1단계 마감 마일스톤(2026-12-18, 사용자 지시): 두 단계 IR에 맞춘 리팩토링을 마일스톤으로 넣었다(계획 4절 M1 ~ M5).
  순서는 이렇다. 공용 부분을 먼저 꺼낸다(드라이버 `codegen.zig`, `inline_policy.zig`, `bc_emit.zig`는 공용 방출만). MIR
  주석이 트리를 명세로 삼지 않게 한다. 남은 대체를 덮는다. MIR을 기본으로 한 릴리스를 한 번 낸 뒤 트리를 지운다. 그러면
  삭제는 `bc_gen.zig`와 옵션 · 시험 조건을 빼는 일이 된다.
  - M1 ~ M3은 2026-12-18에 끝났고 바이트코드는 변하지 않았다. M4의 첫 시도는 프레임 회귀로 되돌렸다.
  - 코퍼스에서 대체가 0이라는 것은 덮었다는 증거가 못 된다. 시험이 칸 배치를 타지 않았기 때문이다. 대체를 지울 때는 그
    분기를 실제로 타는 입력으로 트리와 프레임을 비교한다.
- 프레임 한도 대체(2026-12-18): MIR 생성 중 프레임이 65535 레지스터를 넘으면 그 함수의 출력을 되돌리고 트리로
  만든다(`mir_bc.Snapshot`). 칸 배치가 모든 꼴을 덮을 때까지, 트리가 받는 프로그램을 MIR이 거부하지 않게 하는
  안전망이다. M5(트리 삭제) 전에 이 대체가 0이어야 한다(계획 M4c).
- M4c · M4b(2026-12-19): 알려진 꼴에서 프레임 한도 대체가 0이 됐다. 남은 것은 트리도 거부하는 것뿐이다.
  - 칸 배치의 정책 넷은 서로 다른 꼴을 받는다. 그래서 하나로 넘치면 다음 정책으로 다시 배정한다(`mir_bc.policies`).
    트리가 없어도 같은 시도를 하므로 M5 뒤에도 남는다.
  - M4b는 닿는 계열 B1 ~ B5를 덮거나(never 식, 크기 0 값) sema 오류로 옮겼다(fallthrough, `cunion` · 부분 벡터 `==`).
    기록은 계획 8절 끝.
- M5 트리 삭제(2026-12-20): MIR을 기본으로 한 릴리스(0.5.12) 뒤에 트리 경로를 지웠다. 이제 코드 생성은 트리 IR → MIR →
  바이트코드 하나다. 지운 것은 다음과 같다.
  - `bc_gen.zig`(2,874줄), `-Dmir`와 `cy.UseMir`, verify 17단계, 시험의 `test_config.mir` 조건
  - `chunk.zig`의 트리 상태: `cancel_sites`, `cancel_replay*`, `inline_ctx`, `inline_local_base`, `blockJumpStack`과
    점프 패치 함수
  - `InlineCount.pinned`, `bc_param_pinned`

  트리로 물러나던 두 자리는 컴파일 오류가 된다.
  - `mir_lower`가 받지 않는 꼴(`error.MirUnsupported`)은 'Internal error: the code generator does not cover ...'로 가장
    안쪽 노드에 보고한다. sema가 막는다고 본 분기이므로, 여기에 닿으면 컴파일러 결함이다.
  - 정책 넷이 모두 넘치는 프레임은 트리와 같은 'The function's locals and temporaries are too large...'를 넘친 지역
    변수의 위치에 낸다.

  지우면서 감사의 빈틈 하나가 드러났다. 몸체가 있는 `#[extern]` 함수(`Func.type == .extern_`)는 `lowerFuncBlock`이 `-v`
  출력 없이 트리로 보내서 코퍼스 감사에 잡히지 않았다. 이제 보통 함수의 몸체로 내린다. C는 트램펄린으로 부르고,
  `beginFunc`와 `endFunc`는 공용이다. 기록은 계획 8절 끝.
