# HANDOFF (2026-12-17): MIR 2단계 시작, 인라인 끝. 다음은 복사 전파

진행 중인 일과 다음 할 일만 적는다. 끝난 항목의 원문은 `docs/history/handoff-archive-2026-12.md`(맨 끝 절이 2026-12-14에 옮긴
일곱 번째 세션). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`, 결정은 `docs/decisions/INDEX.md`, 발견
이슈는 `docs/study/10-findings-register.md`(6절에 N-1 ~ N-93).

## 목표

Cyber fork를 Python · Perl · Shell 대체 스크립트 CLI로 다듬는다. 0.5.11을 냈다(2026-12-14). 다음 순서는 사용자
결정(2026-12-13): 새 예제 범주.

## 현재 브랜치

`master`, origin과 같다. push는 지시 때만.

## 현재 상태

- 최근 릴리스 0.5.11(2026-12-14, 태그 `2d209286`, `build-463-2d20928`, Latest). 기록은 노트 "검증" 절과
  `project_fork_release_ci.md` 끝.
- 릴리스 커밋의 CI에서 12-11부터 이어진 Windows 실패(libcyber 예제 `ws2_32` 링크, `glob`의 Windows 경로, 디렉터리를 연
  `hash.file`)를 태그 전에 고쳤다(`68cfab2e` · `2d209286`). 다음 릴리스 전에는 master CI가 녹색인지 먼저 본다.
- cyber.nvim `a55834d` · tars-agent `c3d5228` push함. cyber.nvim `task test`의 health 검사 'an older cyber-lsp is a warning'
  하나가 이 변경 전에도 실패함(원인 미조사).

## 완료된 작업 (2026-12-17 밤: MIR 2단계 인라인)

사용자 결정(2026-12-17): 1단계 완료 점검 대신 2단계로, 인라인부터. 계획 8절 "2단계 ... 첫 조각".

- [x] `e27b840f` lowering 중 인라인(`mir_lower.lowerInline`, 조건은 트리와 같음). callee pad → 호출 pad 사슬, `inline_sites` 구간은
  `mir_bc.enterSite`. 인라인 켠 `-Dmir`에서 예제 셋의 모든 함수가 MIR로 간다. 시험 `functions/inline_cancel.cy`. 세 빌드 전체 시험 ·
  `task verify` 통과, Fable 리뷰 버그 없음(트리만의 N-96 등록)
- 명령 수는 트리 대비 +6 ~ +13%(매개변수 · 반환 임시의 `mov` 사슬, `&local` 인자 바인딩 없음). 다음 조각 복사 전파가 없앨 몫
- 측정(ReleaseSafe): 본문 시간 for +42% · heap +28% · fiber +21% · fib +17% · alloc +13%, `cyber compile` fmt +24% · port_scanner +32%.
  `-Dmir`을 기본으로 켜기 전에 복사 전파가 필수

## 다음 할 일 (MIR 2단계)

1. 복사 전파 · 블록 이어 붙이기(계획 4절 2단계 3번): 호출 결과 → 임시 → 목적지의 `mov` 사슬, 인라인 매개변수 바인딩, `goto`만 있는
   블록. `mir_bc.forwardLen`은 같은 블록의 이웃 문장만 본다. `p = &x`(한 번만 정의, 대입 · 주소 없음)면 `p.*.f`를 `x.f`로(트리의
   `addr_of_local_arg`).
2. 그다음 SROA(`project_bc_register_fields.md`, `fold_rec_offset`), 그리고 bc_gen의 같은 최적화 지우기. 완료 기준: 벤치 본문 시간이
   1단계와 같거나 낫고 컴파일 시간 예산 안.

## 완료된 작업 (2026-12-17 밤: MIR `[..N]T` · 크기 0 전역)

계획 8절 "열아홉 번째 조각".

- [x] `fd84fce1` N-95 고침(두 경로 공통): `[..N]&T`의 원소가 스택 이동 때 고쳐지지 않음. 시험 `types/partial_vector_stack_grow.cy`, unreleased 반영
- [x] `fbbbd5c6` `[..N]T` 값 · `init`, 크기 0 전역의 `set_global`을 MIR로. 이제 트리 경로에 남는 함수는 `large operand before a call` 둘뿐. 세 빌드 전체 시험 · `task verify` 통과, Fable 리뷰 버그 없음

## 완료된 작업 (2026-12-17 저녁: MIR await · suspend · fiber_resume)

계획 8절 "열여덟 번째 조각".

- [x] `await`(terminator `suspend_` kind `await_`, 재개 때 같은 명령이 future 레지스터를 다시 읽음) · `suspend` · `fiber_resume`(배치 ·
  cancel site 없는 호출)을 MIR로. 시험 `concurrency/fiber_stop_sites.cy`. 집계: `src/test` · 예제 1,698 파일에서 트리 경로에 남는
  함수는 여섯(`large operand before a call` 둘, 크기 0 전역 `set_global` 둘, `declare_local PartialVector` 둘)

## 완료된 작업 (2026-12-17: MIR 제너레이터)

계획 8절 "열일곱 번째 조각".

- [x] `b3e5c45b` N-94 고침(두 경로 공통): 제너레이터 함수를 함수 값으로 부르면 프레임이 호출자 지역을 덮음. `emit.callRetSlotType`.
  시험 `concurrency/generator_values.cy`, unreleased 반영
- [x] `e7831d72` 제너레이터 몸체(`ret_gen` · `yield` · deinit 코드) · 제너레이터 호출 · `gen_next` · `gen_end`를 MIR로. 모델: `return_gen.resume_`,
  `yield_end`, deinit 블록은 정상 후속의 첫째(명령 바로 뒤 배치, 재개 오프셋은 fixup). 예제의 제너레이터 · main이 모두 MIR로 가고
  남은 것은 core `await_` · `fiber_resume`뿐. 세 빌드 전체 시험 · `task verify` 통과. Fable 리뷰 반영(deinit 코드를 몸체 뒤에 두면
  긴 제너레이터에서 `jump`가 닿지 않음)
- [x] 값으로 끝나는 제너레이터(`return v`): 사용자 결정(2026-12-17)으로 `return v`의 값 다음 `next`가 `none`을 한 번 더 주고
  끝난다. sema에서 `return v`를 끝내지 않는 `yield` + `set_ret none` + 끝 `yield`로 낸다(`a10eb708`, verify 통과)

## 완료된 작업 (2026-12-16 밤: MIR main 블록)

계획 8절 "열여섯 번째 조각".

- [x] `2a7f9d06` main 블록을 MIR로(`mir_lower.lowerMainBlock` · `mir_bc.genMainBlock`). 레지스터 0 예약, 끝은 `end`, cancel site
  없음. REPL 이월 지역은 sema가 IR로 풀어 두어(`@trackMainLocal(&x)`) 따로 할 것이 없었다. 예제 67개 중 64개의 main이 MIR로 간다
  (남은 셋은 제너레이터 호출). `src/test`에서 남는 main 22건: 제너레이터 호출 · `declare_local PartialVector` · `set_global` ·
  `suspend_`. 세 빌드 전체 시험 · `task verify` 통과, Fable 리뷰 버그 없음
- [x] `7c8cedb0` wasm 시험 실패 둘: `call_empty_values.cy`의 `spawn`(wasm에 스레드 없음)을 `call_empty_spawn.cy`로 떼어 wasm에서
  건너뜀, `modules/retry.cy`의 fiber 두 개 재시도 순서가 부하에서 뒤바뀌던 것(간격 10ms → 40ms)

## 완료된 작업 (2026-12-16 저녁: MIR 작은 미지원 사유 정리)

사용자 지시: 집계를 새로 돌리고 작은 미지원 사유부터 정리. 계획 8절 "열다섯 번째 조각".

- [x] 집계(`-Dmir -Dno-inline`, 파일마다, 트리 경로 함수 2,790): `fiber_resume` 1,580 · `await_` 895 · `suspend_` 96 · `gen_next` 64 ·
  `FnTuple` 매개변수 54 · `gen_end` 33 · `Vector` 반환 26 · `call of a generator` 16 · `call` 16 · 나머지 한두 개씩
- [x] `8f38410b` 크기 0 값(`isVoid`가 크기 0 구조체 · 벡터도 받음: `FnTuple`, `[0]T`, `[3]void`), 좁은 정수 범위 case의 `cmp`,
  `&n.next.?`, `^T` 위 `.!case`, `void`의 `==`, never 호출의 전역 초기화. `call` 16도 같이 없어짐(크기 0 인자). 시험
  `functions/call_empty_values.cy`. 세 빌드 전체 시험 통과(1,601). 남은 작은 사유는 `large operand before a call`(2단계) ·
  제너레이터 호출뿐
- [x] `9f8f6dea` Fable 리뷰 반영(`set_global` never 갈래의 `endTemps`)과 두 경로 공통 기존 결함: N-82 크기 0 전역의 컴파일러 panic,
  N-93 범위 case의 음수 시작(`case -5..5`가 컴파일 안 됨) · 좁은 정수 범위 끝값이 타입을 넘으면 조용히 잘림(이제 컴파일 오류,
  깨지는 변경). unreleased · docs.md 반영
- [x] `9f8f6dea` 기본 · `-Dmir -Dno-inline` 전체 시험 통과(1,604). Fable 리뷰가 회귀 하나를 찾음: 음수 리터럴을 고치자 `r64`의
  `case -5..5`가 조용히 통과해 틀리게 맞음. `r64`는 끝값을 `r64`로 평가하고 부호 없이 비교하도록 고침(같은 뿌리의 기존
  `case 1..0xffff_ffff_ffff_ffff` 거부도 풀림). 깨지는 동작: 제네릭 안 `case 0..300`이 `byte` 특수화에서 오류, `byte`의
  `'가'..'힣'`도 오류

## 완료된 작업 (2026-12-16: MIR 리뷰가 찾은 두 경로 공통 결함)

사용자 지시로 등록부의 열린 결함을 고쳤다. 모두 트리 · MIR 두 경로 같음, 기본 · `-Dmir -Dno-inline` 전체 시험 통과.

- [x] `f8f34144` N-90 `if` 식 결과가 갈래의 조기 반환 · cancel에서 해제됨(crash). N-91 갈래 결과(`!else` · `?else` · `if` · `or`)가
  리터럴 필드에서 cancel 때 샘: `sema_expr.takeHiddenResult`(9곳). N-92 `^T{...}` 상자를 필드 계산 뒤에 만듦(트리만). N-88 호출 결과
  `cunion` case 읽기, 같이 임시 값의 필드 대입(`mk().a = 3`, `+= `)을 컴파일 오류로(깨지는 변경, docs.md에 적음)
- [x] `2985f571` N-89 `cunion` case의 스택 포인터 표시(`mark_stack_ptr_bytes`의 `c_union`, 조건 없음)
- [x] `d1f507ea` N-87 `^Dyn` 수신자 · `Func` callee를 인자가 바꾸면 UAF: `sema_call.holdCallee`(`project_eval_order.md` 끝 절).
  `-Dmir -Dno-inline` 전체 시험 통과(1,597)
- Fable 리뷰(커밋마다 하나) 반영:
  - `a4f723aa` N-89: 결함 없음. 시험에 중첩 · 래핑 cunion을 더하고 docs.md에 정수 case 제약을 적음
  - `9bf61501` N-87: `^T` 필드를 지역 루트로 분류하던 것(별칭 · 전역으로 바꾸면 UAF), 인자 전 `&&` 빌림, 인자 0개 호출과
    연산자 경로의 trait 호출. 기본 · `-Dmir -Dno-inline` 전체 통과(1,597)
  - `dcd63cb1` f8f34144: 갈래 결과 이동 표시를 관리 타입만, 잡을 때 그 숨은 지역을 다시 살림(`Local.branch_result`, 130개에서
    지역 한도에 걸리던 회귀). `mk().i.a += 3` 거절, 임시 값 안 배열 원소 대입 거절(새 오류 'Cannot assign to an element of a
    temporary value. ...'). 기본 · `-Dmir -Dno-inline` 전체 통과(1,600). 남음: `two()[0].a = 3`(값 배열 결과의 원소 필드)이 조용히 통과(기존 구멍, N-88 줄에 적음)
- tars-agent · cyber.nvim: 반영할 것 없음(새 오류 문구 둘, 문법 변화 없음, tars-agent 문서에 해당 절 없음)

## 완료된 작업 (2026-12-14: 0.5.10 뒤 코드 리뷰와 0.5.11 준비)

카테고리별 Fable 리뷰 다섯(빌림 · 네이티브 std · `.cy` std · 컴파일러/VM · 동시성)과 고침 리뷰 둘. 재현 파일은
`/private/tmp/claude-501/s/189295535154/scratchpad/review_*`, `fixrev_cases`, `fixrev2_cases`.

- [x] `700fd018` `no_proxy=':80'` panic, 빈 zstd 입력 성공 → `Corrupt`
- [x] `15baec79` fiber 안 `net.connect`가 취소되면 fd 누수(라운드마다 ~100개). `Conn`에 담아 소멸자가 닫음
- [x] `eb0ab3ec` · `a3751ce6` · `3f1375ab` N-46 오탐: `&self` · `scope` 주인의 prev · best 루프, 중첩 `for`는 다시 받음
  (`loopKeepsHeldBorrow`가 `gained`와 `firstHiddenHolder` 뒤 지역을 건너뜀). 주인을 읽기만 하는 인덱스 루프를 받는 텍스트
  판정(`isReadOnlyUse`)은 리뷰 두 번이 우회(`xs[0] << v`, 탭 대입, `&&(xs[0])`, 구조 분해 대입, 괄호 수신자, `type str` 가림)를
  재현해 되돌렸다. 인덱스 루프는 깨지는 변경으로 노트에 적음
- [x] `4c83fce0` 성능 blocker: N-18 뒤 raw 포인터 인자에도 `@borrow_push`가 붙어 core 템플릿이 최대 3.7배 느렸다. 0.5.10 수준 회복
- [x] `53497ee7` 큰 리터럴 오류를 리터럴 위치에서, 갈래 256개 이상 `switch` · `case` · enum panic 고침(IR 필드 u32), choice는 256개까지
- [x] `1e4b4e61` · `7aaa37bf` std minor: url `[zz]` · `[:]`, glob 닫히지 않은 `{`, csv float 넘침 · BOM, macOS `cache_dir` 상대 HOME,
  `parse_args`의 `-inf`, `term.paint` 재개
- [x] `a5a79cef` 이름 세기가 보간 안 문자열 `'%{f('}')}'`의 `}`에서 끝나 N-46 우회 · 'Internal error'(0.5.10부터)
- [x] 릴리스 노트 `docs/releases/0.5.11.md`(요약 · 호환성 새로 씀, 본문은 unreleased 절), 버전 세 곳

## 0.5.11 리뷰가 남긴 것 (다음 패치 후보)

- 큰 리스트 · 맵 리터럴을 조각 벡터로 나눠 낮추기(지금은 65535바이트 한도 오류)
- N-59 panic한 spawn 스레드의 `os.Trap`이 남음, N-60 종료 시 `trapWait`의 해제된 state 읽기, N-61 범위 슬라이스 버퍼 공유 UAF
- 과부하에서 `http.get`이 가끔 `error.Unknown`(재현 불안정, `waitConnected`의 errno 매핑 의심)
- Linux `connectIp`의 `SOCK_CLOEXEC` 원자성, 사용자 `@send` 도중 panic 시 스레드 객체 누수
- O-21 `memsetz`가 작은 구조체 생성을 ~40% 느리게(빈칸만 지우기), cte의 `=> return`이 'Unsupported'
- N-62 `fallthrough` 바로 뒤 `else`의 Debug panic, N-63 지역을 선언하는 갈래 뒤 범위 갈래의 'Expected next IR local'
- 왼쪽 결합 체인(`+` 257항 등)이 중첩 한도 256에 걸림: 반복으로 풀기
- 인덱스 루프 N-46 오탐을 sema 기록(주인에 대한 `&&` · 대입 · 이동)으로 판정하는 방식

## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). 지역
  흐름이 너무 많아(갈래 값, `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소) 꼴 대조로는 닫히지 않는다.
- trait 호출 대상을 실행 시간에 표시: 대상 타입 · 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 못 만든다.
  VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관 시 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부해 하지 않았다(N-43에 남김).
- 시험 함수 안 지역 이름을 main 지역과 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는 이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 씀).

## 빌림 다음 할 일

마감 계획은 끝났고 N-58도 닫았다. 남은 빌림 항목은 등록부 N-56(`[]T` 사본 버퍼 공유, 1.0 전 설계) · N-57(참조 목록 빌림 순회 뒤
다른 참조로 변경), N-54의 `getRef()[0] = v`, 조건 인자 안쪽 갈래 오탐.

## 핵심 파일

- 실행 시간 표시: `src/sema_alias.zig` `anchorOf` · `findAnchor` · `cloneAnchor`(참조 수신자 원소), `keptPlaces`(갈래 값 되돌아가기,
  `readsGoneLocal`), `holdPending`(`_multi` 되짚기), `markLoopBranches`, `noteBranchValue`(`alias_global_created`), `holdsMark`
- 빌림 검사기: `src/sema_borrow.zig` `checkLoopOwners` · `checkLoopOwner` · `loopKeepsHeldBorrow` · `followedByBreak`,
  `addFieldBorrowLoan`(주인 없는 빌림, `out.p = &G` 오류), `placeThroughShared`(호출 결과 span)
- 쓰기 검사: `src/sema_assign.zig` `semaAssignToIndexStmt`의 `@set_index` 갈래, lambda 캡처: `src/sema_local.zig` `captureParentLocal`
- 문서: `docs/decisions/project_alias_exclusivity.md` "마감 판정" 절과 세션 3 항목, `project_borrow_model.md` N-46 절,
  `docs/study/10-findings-register.md` 6절 N-52 ~ N-58

## 다음 에이전트에게

빌림 마감은 끝났다. 시험 케이스 기대값은 `/private/tmp/claude-501/n53/gen.py <case>...`로 만들었다(없으면 `cyber`의 stderr를
`--cytest: panic|error` 꼴로 옮긴다). 전수 비교는 `git worktree add`로 기준 커밋을 따로 빌드하고 `xargs -P 6`으로
`cyber compile`을 돌린다. 구현마다 Fable 리뷰, 문서 반영, 커밋. Fable 리뷰는 `git archive <커밋>`으로 따로 빌드하게 해야
작업 트리 수정과 섞이지 않는다.

## 지금 하던 일: 중간 IR(MIR) 도입

사용자가 2026-12-14에 시작을 지시했다. 결정 `docs/decisions/project_mid_ir.md`, 계획과 단계별 기록
`docs/specs/2026-12-14-mid-ir-plan.md`(8절). 코드 이름 `mir`(사용자 결정).

- [x] 0단계: 기준선(`src/tools/bench_baseline.sh`), `bc_gen.zig` → 트리 순회 + `bc_emit.zig`(방출기) 분리(67개 예제의
  정규화 바이트코드 같음), 정규화 덤프 `src/tools/bc_norm.py`, `src/mir.zig`(모델 · 출력기 · 검증기) + `lib_test/mir.zig`
- [ ] 1단계 진행 중: `-Dmir`(`cy.UseMir`) 뒤에 `src/mir_lower.zig` · `src/mir_bc.zig`. `bc_gen.genFuncBlock`이 함수마다
  MIR을 먼저 시도하고 못 내리면 그 함수만 트리 경로로. 함수 머리 · 꼬리는 `emit.beginFunc` · `emit.endFunc`. 첫 범위와 규칙,
  확인 결과, 넓힐 순서는 계획 8절 "1단계". `zig build test -Dmir` 통과(인라인할 호출이 있는 함수는 트리 경로에 남김).

### 1단계 다음 할 일

- 2026-12-14 ~ 15 조각(계획 8절 "네 번째" ~ "여섯 번째 조각"과 그 리뷰 절): 관리되는 값(`^T` · `str` · 구조체 전부, `drop`
  terminator, `retain`, `str` 내장 `intrinsic`, `&x.f`) `44ea47b1`, 옵션 · choice · `Result`(`init_case`, `unwrap_nz` ·
  `unwrap_addr`, `release_opt`) `1cc823b8`, 리뷰 반영(`lift(init)` 상자에 바로, scratch는 `liveTop`부터) `c6a51d17`, 벡터 · enum ·
  포인터 비교 · `-> never` `e6d037ce`, 큰 순서 복사는 트리 경로 `da798426`, 컴파일 시간 빠른 고침 `df87dc70`.
- 2026-12-15 조각(계획 8절 "일곱 번째" · "여덟 번째 조각"): 함수 포인터 · 함수 union 호출과 값(`0d28ff58`), 재해석 읽기
  (`Ptr`를 `Raw`로 읽는 `deref`) · `&(as[T] x)` · 버리는 `!void`(`cc42b321`). Fable 리뷰는 MIR만의 버그 없음, 공통 버그 N-76 등록.
  "아홉 번째 조각": `extern` 호출 · extern 함수 포인터(callee `extern_ptr`), `-v` 추적의 디스패치 `call_host` panic 고침(`7932f7c9`).
  Fable 리뷰는 MIR만의 버그 없음, 두 경로 공통의 기존 결함 N-77(extern 콜백 안 스택 성장 crash) · N-78(본문 있는 `#[extern]` 함수의 직접 호출이 EvalError) 등록.
- "열 번째 조각"(2026-12-15): 전역(`global` · `set_global` · 필드 · `&G`) `b00d9f20`. Fable 리뷰 반영 `4e206247`: 이항 연산 ·
  비교의 왼쪽이 포인터를 거친 자리면 오른쪽 호출 전에 읽고(`lowerLeft`), 전역에서 닿는 받는 쪽 포인터는 먼저 읽는다(`isPlacePath`).
  같은 날 트리 경로의 받는 쪽 포인터 읽기 시점도 플랫폼마다 같게 고침 `9fff680f`(wasm에서만 `call_struct_places.cy` 실패,
  N-64, `project_eval_order.md` "받는 쪽 포인터"). 공통 기존 문제 N-79 · N-80 등록.
- "열한 번째 조각"(2026-12-15): `void` 값(지역 · 매개변수 · 호출 결과 · `Ptr[void]` 읽기 · `?void` init · `void` 인자)
  `cbf7d901`, 리뷰 반영(`?void` 태그는 상수만, `void` 필드 `init`의 죽은 상수 없앰) `5477dc9c`. Fable 리뷰는 MIR만의 버그 없음, 공통 기존 버그 N-81(`void` 인자 평가 순서 · cancel 누수, `sema_move.seqPushEntry`) · N-82(`void` 전역 컴파일러 panic) 등록. 같은 날 `==`의 error · 오류 집합 · `symbol` · 함수 포인터 `46c93f16`(Fable 리뷰 버그 없음). `void` 자리에 주는 값은 `lowerVoid`로 평가만 하고 대입을 내지 않는다. 모든 파일의 core `@send[void]` ·
  `@send_bytes[void]` · `Future[void].@receive`가 MIR로 내려간다. 고유 (함수, 미지원 사유) 쌍 390 → 282.
- "열두 번째 조각"(2026-12-16): 람다 몸체(클로저 지역 = callee 칸, 캡처 값은 `capN` 투영, `captured` 명령)와 람다 값
  (`func_ptr` · `closure` rvalue, 사본 캡처는 `move`로 `owned_capture_bit`). 계획 8절 "열두 번째 조각". 시험
  `functions/call_closure_values.cy`. 람다 미지원 사유 206 → 0, 고유 (함수, 미지원 사유) 줄 282 → 219. Fable 리뷰는 MIR만의 버그 없음. 반영:
  캡처 레지스터 0x8000 이상을 두 경로 모두 컴파일 오류로(`emit.checkCaptureReg`, 트리 경로는 segfault였음), 빠져 있던
  `call_void_values.cy` 등록. 공통 기존 버그 N-83(pinned 클로저의 함수 포인터 사본 누수) · N-84(캡처 `^T` 필드의 `&&`) ·
  N-85(캡처 변수의 주소 · 대입이 내부 문구) 등록.
- "열세 번째 조각"(2026-12-16): trait 객체(`&Dyn[T]` · `^Dyn[T]`, 레지스터 둘)와 trait 호출(callee `trait`) `a52335d3`. 계획 8절
  "열세 번째 조각". 시험 `functions/call_trait_values.cy`. `declare_local Borrow` 미지원 사유가 없어졌다. 같은 커밋에서 두 경로 공통의
  N-86(스택이 옮겨진 뒤 `&Dyn[T]` 수신자가 해제된 스택을 가리킴, write after free)을 고침(`bc_emit.mark_stack_ptr_bytes`). Fable
  리뷰는 이 조각의 MIR 버그 없음. 반영: MIR 호출 지점의 반환 칸 표시(`mir_bc.markSiteSlot`, 앞 조각부터의 MIR 결함), 공통 N-87 등록.
  재현 파일 `/private/tmp/claude-501/s/277647973355/scratchpad/review_trait/t`.
- "열네 번째 조각"(2026-12-16): `cunion` 값 · `init`, 필드 읽기의 choice 태그(`int` → enum)와 `cunion` case, 크기 0 구조체의
  `^T{}` `e18f8d16`. 시험 `types/cunion_values.cy`. `field` 미지원 사유 66 → 0(core `@destruct` · `@copy` · `@eq`). 크기 0 벡터
  (`[0]int`, core `**`)와 크기 0 구조체 지역은 남김. Fable 리뷰는 MIR만의 버그 없음, 공통 기존 결함 N-88 · N-89 등록(뒤에 고침). 같은 날 돌아오지 않는 호출의 대입(`x := r !else fail(..)`) `f68af7cc`:
  `set_local` 미지원 사유 57 → 0(예제 `main` 29 포함). Fable 리뷰는 MIR 버그 없음, 공통 N-90 · N-91을 찾음(고침).
- 2026-12-16 집계(`-Dmir -Dno-inline`, 열세 번째 조각 뒤): `fiber_resume` 1,562 · `await_` 887 · `suspend_` 94 · `field` 66 ·
  `gen_next` 64 · `set_local` 57(`main` 29, `@index` 9) · `parameter type FnTuple` 54 · `gen_end void` 33 · `return type Vector` 26 ·
  `call` 17 · `call of a generator` 15. 집계는 `-v` 출력이 커서 약 10분, `rg -a`로 거른다.
- `src/test` · 예제 전체(`-Dmir -Dno-inline`)에서 트리 경로에 남는 미지원 사유(람다 뒤, 파일마다 센 수): `fiber_resume` 1,554 ·
  `await_` 883(core의 `run` · `await`가 파일마다), `suspend_` 94, `declare_local Borrow` 84, `field` 66(`@destruct` · `@copy` ·
  `@eq`), 제너레이터 `gen_next` 64 · `gen_end` 33, `set_local` 56(`main` 28, `@index` 9), `parameter type FnTuple` 54,
  `return type Vector` 26, `parameter type Ref` 21, `call` 20. 집계 방법은 `fd -e cy . src/test examples | xargs -P 6`로
  `cyber -v compile`(Debug `-Dmir -Dno-inline`)의 'stays on the tree IR' 줄을 모은다(`meta/ct_eval_work_error.cy`는 Debug에서 매우 느려 뺀다).
- `-Dmir -Dno-inline`에서 예제 셋(`fmt` · `port_scanner` · `collatz`) 함수 약 1,900개 중 트리 경로에 남는 것 31개(`void` 조각 뒤).
- `zig build test -Dmir -Dno-inline`에서 `concurrency/scope_timeout.cy`가 다른 무거운 작업과 겹치면 시간 문제로 가끔 실패한다(단독으로는 통과).
- Fable 리뷰: 모든 조각 반영 끝. 벡터 조각 리뷰는 MIR만의 버그 없음, 두 경로 공통 버그 3건 중 N-68(관리 자리 대입의 이중
  평가 · double free)은 N-66과 함께 고침. 2026-12-15에 N-74(`^T` 수신자의 `@set_index` · `@set` 이중 호출) `194bdb78` · `03b6fa14`,
  N-72(전역 · 되살린 멤버 대입 순서) `36a6560a`, 리뷰가 찾은 N-75(부분 이동 상태를 cancel pad 서명에 넣음) `03b6fa14`를 고쳤다.
  남은 공통 버그는 등록부 N-65 · N-67 · N-69 ~ N-71 · N-73.
- 컴파일 시간: 인라인 켠 기본 빌드끼리는 fmt `cyber compile` 22.2 → 22.8 ms(+2.8%)로 예산 5% 안(2026-12-15, `a4b74347`).
  인라인 끈 빌드끼리는 +10.4%. MIR 고유 비용(내리기 약 480, 배정 약 430 샘플)이 고르게 퍼져 있어 작은 고침으로는 더 줄지 않는다.
  2단계(MIR 인라인, 인자 칸 합치기)에서 다시 본다. `6a3cbe44` 선형 주사 배정, `5e1513eb` 함수 사이 버퍼 재사용(`Compiler.mir_cache`) · 정렬 없는 배정 ·
  고정점 라운드 줄이기. 인라인 끈 빌드끼리 fmt `cyber compile` +16.5% → +10.9%, 실행(덤프 없음) +14.1% → +11.5%, 예산 5%.
  기록은 계획 8절 "컴파일 시간 줄이기". Fable 리뷰 버그 없음. 할당 줄이기는 한계에 왔고 지점 배치 증분화는 효과가 없어 되돌렸다.
  남은 MIR 고유 비용: 내리기 약 530, 배정 약 420(데이터 흐름 · 구간 약 270), `setSiteLayout` 약 150 샘플(fmt 500회). 다음 후보는
  패스 줄이기: 구조화된 트리 IR에서 내리기가 지역 구간을 바로 내 고정점 없애기, 인자 칸 합치기(`mov` +2,700, 2단계 항목과 겹침).
  프로파일은 `-Dstrip=false` 빌드를 xctrace로(dev-notes): `src/tools/profile/record.sh <bin> <out-dir>`(500회 기록 · 집계),
  `children.py`, `leaf.py`, `callers.py --skip-alloc`. 출력 비교는 `bc_norm.py diff`의 'changed' 수로(종료 코드는 늘 0). 측정은 다른 무거운 작업이 없을 때.
- 그 뒤 덮는 범위(2026-12-17 열아홉 번째 조각 뒤): 큰 피연산자(`call_large_struct_frame.cy`, 2단계)뿐. 다음은 1단계 완료 기준
  (계획 4절: 기본 · `-Dmir` 두 번 시험, 누수 0, trace 일치, 벤치 ±3%) 점검과 `-Dmir`을 기본으로 켤지 결정, 그다음 2단계.
- 호출 인자 · 결과의 `mov`(계획 8절 "남은 것" 3)는 2단계 레지스터 합치기 항목.
- 확인 명령
  - 빌드: `zig build cli -Dmir -p zig-out-mir`(트리 경로 바이너리 `zig-out/bin/cyber`와 나란히), 인라인 없이는
    `zig build cli -Dmir -Dno-inline -p zig-out-mir-ni`.
  - 덮은 범위: Debug `-Dmir` 바이너리에 `-v`를 주면 트리 경로에 남은 함수마다 `mir: ... stays on the tree IR: <미지원 사유>` 한 줄.
  - 생성 코드 비교: 같은 최적화 모드로 두 바이너리의 `cyber compile examples/X.cy` 뒤 `python3 src/tools/bc_norm.py diff A B`.
  - 시험: `zig build test -Dmir`(약 15분). 시간: `src/tools/bench_baseline.sh <ReleaseSafe cyber> <out>`, 기준선은 계획 8절 표.
  - trace 빌드는 내린 몸체마다 `mir.verify`가 돌고, 어긋나면 MIR 덤프와 함께 panic한다.
- 비스칼라로 넓힐 때 읽을 곳: `bc_gen.zig`의 `gen_field` · `fold_rec_offset` · `gen_init` · `gen_init_to` · `gen_deref` ·
  `gen_set_field` · `pushRelease`, `bc_emit.zig`의 `mark_stack_ptr_regs` · `push_site_ptr_layout` · `push_load` · `push_store`.
  포인터 배치는 `mir_bc.setSiteLayout`이 지점의 may-live 지역 타입으로 만든다. 1단계 완료 기준은 계획 4절(기본 · `-Dmir` 두 번 시험, 누수 0, trace 일치, 벤치 ±3%).
- 같은 날 검토만 한 것: `project_jit_gate.md`(JIT는 관문만), `project_general_purpose.md`(범용화 우선순위)

## 지난 일: karan Networking 범주

결정 `docs/decisions/project_net.md`(끝의 "예제가 드러낸 빈 곳"). 계획한 넷(whois · port_scanner · site_checker ·
ip_country) 모두 끝.

- site_checker가 더한 것: `Response.url` · `redirects`(`Redirect.location`), reason 제어 문자 → `BadResponse`, `spawn`의
  overload 인자 수 선택, `Map`과 `Map` 필드 레코드 보내기(`HashMap.@send`, `@alloc_in`), `Future.await`의 `NoCopy` 이동.
  남은 것: 같은 인자 수 overload의 `spawn`은 오류, `HashMap.@send` · `Slice.@send` 중간 실패 시 dst 힙 누수 가능(미검증),
  `switch` 식 갈래에 블록 없음.
- `core.cy`를 고치면 `python3 src/tools/remap_core_lines.py`를 한 번(두 번 돌리면 두 번 밀림).
- ip_country가 더한 것: `net.parse_ip` · `IpAddr` · `parse_prefix` · `Prefix`, `os.cache_dir`, `switch` 식 갈래의
  `=> continue` · `break` · `return`(값 갈래 안 `?else continue`의 double free, 문 `switch`의 블록 뒤 `=> expr` panic도 고침).
  남은 것: `const`에서 `parse_prefix`(cte가 식 안 `?else return` 미지원), `FileInfo`의 `time.Time` mtime, `resolve`가 `[]str`.
- 예제마다: 오프라인 데모(가짜 서버 `net.listen('127.0.0.1', 0)` + `spawn`), docs.md 절, compileCase, README 줄, unreleased 절,
  Fable 리뷰. 마찰은 언어 · std에서 고친다(`docs/dev-notes.md` "예제 작업 규칙").

- `net`은 builtin 모듈이 아니라 `@` 내장을 못 부른다
- 남은 한계(`project_net.md`): `connect`가 숫자 주소에도 `getaddrinfo`, 
  `f(?T)` · `f(T)` 겹쳐 싣기에 상수는 모호, send 도중 panic 누수, 세 레코드 넘는 상호 재귀 send, Listener RST 경쟁,
  fiber와 소켓 연동(이벤트 루프) 없음, `if` 식의 옵션 캡처 없음

## 성능 점검 남은 것

결정 `docs/decisions/project_startup_compile_cost.md`. `use os` + `print(1)` 17.8 → 8.6 ms까지 왔다.

- [ ] core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`
- [ ] 벤치에 시작 비용과 새 기능(`Map` · `json` · `regex` · `spawn`) 추가

## 사용자 결정 대기

- [ ] Networking 다음 예제 범주(Networking 끝). 다음 할 일. 제안은 Text 또는 Data(CSV · JSON 변환, 로그 집계)
- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈 위치, netpoller 시기, DB 순서
- [ ] `project_os_files.md` 끝 "예제가 드러낸 다음 후보"의 남은 것: 바이트 크기 포매터, `main` 오류 trace 위치, wasi의 `os`
  (지원 대상에서 빼고 컴파일 오류로 막는 안을 제안함), `Result.is_ok()` · `is_error()`
- [ ] numpy 같은 배열 모듈(0.6 후보): `project_std_ndarray_todo.md`의 "정할 것"을 먼저 묻는다. `random`의 가중치 선택 · 비복원 추출도 그때
- [ ] tars-agent: 능력 결과를 닫힌 error set으로 할지(그쪽 `docs/TODO.md` 60행)
- [ ] effect 시스템 R 채널: 지금은 서비스 trait + `Env` struct 관용구(A안). 암시적 context 파라미터(B안)는 설계 문서 없음

## 열린 구멍 · 작은 할 일

- 빌림: 제네릭 함수의 빌림(`project_borrow_model.md`). 지역에 담은 빌림의 실행 시간 표시는 N-1로 끝.
- 관리 원소 `[..N]T`의 복사(`q := pv`, `[..3]str`)가 실행 시간 'Unsupported: [..3]str'(core `@copy`에 `partial_vector` 갈래 없음).
  컴파일 오류로 막거나 원소 복사를 더할 것.
- `Span`의 빌림 순회(`for v[..] |&e|`)가 없다. 지금은 `&v[i]`.
- F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판.
- 컴파일 타임 `#for` 순회는 `switch` 안에서만.
- error set 남은 한계: `project_error_sets.md`.
- `Dir.walk`: F-258(aarch64 linux `O_DIRECTORY`), 정렬 · 깊이 제한 · `skip_dir` 없음, Windows 미실행.
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 빠진 절이 스물 남짓(동작 영향 없음).
- agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서 거부된다. 세션 겸용으로 바꿀지 볼 만하다.
- `cyber compile src/test/meta/type.cy`가 바이트코드 덤프에서 'integer overflow'(`bytecode.zig` `write_inst`의 `base - ret_size`).
  실행은 된다. 덤프만의 결함.
- `parse_args`: `-min 3`(띄어 쓴 값)은 `min`이 빈 값, 사용법(usage) 생성 없음, 종료 코드 2 경로는 behavior 시험 밖.
- 작은 것: `xs == {}` 오류 문구, `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만, `?.` 뒤 LSP 완성
  미확인, `Duration.truncate` 없음.
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 Windows 실행 확인.
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터 안 `for` 너머 `yield`, 제너레이터를 슬라이스로 모으기, 슬라이스 `map`,
  튜플 분해, 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).
