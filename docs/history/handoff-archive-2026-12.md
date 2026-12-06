# HANDOFF 기록 보관 (2026-12, 0.5.2 ~ 0.5.6 뒤)

2026-12-02 `HANDOFF.md`를 줄이면서 옮긴 원문이다. 고치지 않고 그대로 두었다(당시의 "현재 상태" · "남은 작업"은 그때 기준이다).
지금 상태와 남은 일은 `HANDOFF.md`, 릴리스별 내용은 `docs/releases/<버전>.md`, 결정은 `docs/decisions/`, 발견 이슈는
`docs/study/10-findings-register.md`. 그 전(2026-11-18 ~ 29)은 `handoff-archive-2026-11.md`.

---

## 현재 상태

- 2026-12-02: 0.5.7 릴리스는 사용자 지시로 대기. 준비 변경(버전 세 곳, `unreleased.md` 비우기)은 `git stash`의 "0.5.7 release
  prep"에 있고, 노트 `docs/releases/0.5.7.md`는 추적 안 된 파일로 남아 있다(태그 · 빌드 `TBD`). 재개할 때 stash를 pop하면
  `unreleased.md`가 충돌하니, 그 뒤 들어간 절(아래 "비트 연산 우선순위")을 노트에 옮기고 `unreleased.md`를 다시 머리말만 남긴다.
  노트 요약 · 호환성 절에 비트 연산 변경을 더한다.
- 2026-12-02: 비트 연산 우선순위(사용자 결정, Python · Rust 순서): `**` > `* / %` > `+ -` > `<< >>` > `&&` > `~` > `||` > 비교.
  `parser.getBinOpPrecedence` · tree-sitter `PREC`(코퍼스 사례 추가) · `core/op_precedence.cy` · `docs.md` 연산자 표 ·
  `project_operator_lookup.md` "비트 연산 우선순위" 절 · `unreleased.md`. 저장소 `.cy` 1242개를 tree-sitter 옛 · 새 문법으로 파싱해
  비교, 뜻이 바뀐 정상 파일은 그 테스트 하나. tars-agent 안내 70행 · `docs/TODO.md`(커밋 안 함). cyber.nvim sync 필요.
- 2026-12-02: tars-agent 세션 허용 목록에 `random`(사용자 지시): ADR 0032, 두 로더 · s1 API 거름 · 안내 150행 · 스펙, s1 51개
  통과, `6e29b6b`(push 안 함). 실제로 싣는 검사 7a5는 spike 의존을 0.5.1 이상으로 올릴 때.
- 2026-12-02: error set의 점 리터럴과 편집기 fix(사용자 결정, 모두 권고안). 닫힌 집합 자리의 `.X`(`case` · 대입 · 인자 · 필드 ·
  `==` · `?E` · `E!T`의 `return`), 열린 `error` · `!T`는 추론 안 함(오류), `E!T`에서 이름과 payload 멤버가 겹치면 모호함 오류.
  enum · choice의 빠진 case 오류가 이름을 나열하고 "Add the missing cases" fix(`ReportFix.title` · `CLReport.fix_title` 신설),
  error 이름 오타 fix, 닫힌 집합 `else`의 hint `CL_HINT_SWITCH_ELSE`(LSP `switch-else`, `else` → `case .A, .B`). 결정은
  `project_error_sets.md` 끝 절, `unreleased.md` 세 절, `docs.md`. 16단계 rc=0. tars-agent 안내 157행 · `docs/TODO.md`,
  cyber.nvim README(code action 표)도 커밋(push 안 함). 이어서(사용자 결정): `else` hint는 받는 이름이 셋 이하일 때만
  (`sema_switch.max_else_hint_names`), enum `else` hint와 choice fix의 캡처는 하지 않음. 다음 후보: 0.5.7 릴리스.
- 2026-12-02: cyber.nvim `:checkhealth cyber`가 `cyber-lsp --version`을 읽어 `health.min_lsp_version`(지금 0.5.6)보다 낮으면
  warn(`0feacca`, push 안 함, 사용자 결정: 릴리스 전 health 먼저). `-DEV` 빌드는 그 버전으로 본다(master는 마지막 릴리스 번호를
  달고 있음). 테스트는 가짜 `cyber-lsp`를 PATH 앞에 둔다. 0.5.7 릴리스 뒤 0.5.7로 올린다(아래 "릴리스" 7번).
- 2026-12-02: `0.5.1..HEAD` 코드 리뷰(`/code-review xhigh`)에서 11건. 분명한 9건을 고쳤다(`62b1532a` ~ `7844448e`, 16단계 rc=0):
  F-250(`?.` 결과가 임시 옵션을 빌리면 컴파일러 panic → 오류), F-251(error set 이름 중복 뒤 이중 해제), F-252(`&Self` 비교 연산자
  trait의 무한 해석, 회귀), F-253(빌림 받는 연산자 메서드의 `==` 오른쪽 리터럴, 회귀), F-254(`type P(f !int)`, 회귀), F-255(`b.0.0`),
  F-256(`with Ops`가 빌림을 거쳐 동작), error set newtype의 `with Ops` 거절, `writeValue` doc 주석. `unreleased.md` 끝 절, `docs.md`
  newtype 절 한 문장, tars-agent `docs/TODO.md` 59행(커밋 안 함). 0.5.7로 묶을지 · push는 사용자 지시 대기.
  남은 둘(8번 · 10번)도 A안으로 고쳤다(아래 "남은 작업" 첫 두 항목, F-257 포함).
- 2026-12-02: `project_error_sets.md`의 남은 것을 사용자 결정(모두 권고안)으로 정리했다. 괄호 `if` 합류, 함수 타입 · trait 반환
  집합 공변(파라미터 · 컨테이너 안은 불공변, `os.File.read` · `write`가 `os.Error!int`), 식 람다가 본문의 집합을 그대로 반환,
  `scope` 블록 집합 추론(`E!void` fiber 허용, `s`가 빠져나가면 열린 `error`), 타입 인자 안 `E!%T` 추론(파서 `in_type_args`,
  tree-sitter 문법도), `#[bind]` 직접 호출의 이름 런타임 검사(opcode `chk_err_set`, `cl_future_complete_error`도 집합 검사).
  F-249(지역 `^T` → `^Dyn` 이중 해제)를 변성 테스트 중 발견해 고쳤다. 세 항목은 worktree 에이전트가 구현해 병합했다.
  `unreleased.md`에 절 여섯, `docs.md`에 "Variance of error sets." 절. tars-agent `docs/TODO.md` 59행에 덧붙여 `fc69b2b`로 커밋했다(push 안 함).
  cyber.nvim tree-sitter sync는 `3e58619`(push 안 함).
- 브랜치 `master`, origin/master보다 앞(push 안 함). `Map` · `HashMap`의 `==` 항목 비교(깨지는 변경)도 `unreleased.md`에 있다.
  tars-agent는 안내 두 판 58행 · `docs/TODO.md`를 고쳤고 커밋하지 않았다. `unreleased.md`에 F-247(백틱 메서드 호출 panic) · F-248
  (`type.of`가 식을 실행하고 관리 값을 샘, 이제 `if false` 블록 안에서 검사만, 그 안의 `move`는 오류) 두 절. 검증 rc=0.
- 0.5.6 릴리스(2026-12-01): 태그 `0.5.6` → `05f6e8e0`, 빌드 `build-152-05f6e8e`, 에셋 15개, Latest. 노트 `docs/releases/0.5.6.md`.
  0.5.2 리뷰에서 미룬 여덟 가지(F-239 ~ F-246)를 사용자와 하나씩 논의해 고쳤다: 람다 · 함수 타입의 빌림 반환 금지(건전성),
  관리 값 없는 전역의 `&&`, `^T` 대상 빌림 · `&&T` 읽기 · 값 receiver 호출, 오류 문구의 `&&T` 표기, `#a, b :=` · `#var` 타입,
  `Map[Object, V]`, 목록 안 한 줄 본문 뒤 `,`(파서 `list_depth`), 다중 대입 버퍼 재사용, `parse_duration` 정확한 소수.
  릴리스 run은 arm64 러너 미배정으로 rerun 다섯째에 성공. tars-agent `docs/TODO.md`에 F-239 ~ F-241을 적었으나 커밋하지 않았다.
- 0.5.5 릴리스(2026-12-01): 태그 `0.5.5` → `d2d1028f`, 빌드 `build-141-d2d1028`, 에셋 15개, Latest. 노트 `docs/releases/0.5.5.md`.
  `error` set 타입(`type E error:`, `E!T`, `(A || B)!T`, 이름 · 전파 · `switch` 완전성 검사)과 표준 모듈 전체의 닫힌 집합
  (`os.Error` · `CmdError` · `RunError`, `json`, `toon`, `regex`, `peg`, `time`, core의 `ParseIntError` 등). 결정 · 사양 · 구현 안내 ·
  리뷰 기록은 `docs/decisions/project_error_sets.md`. 계기는 effect 시스템 논의(effect.ts): E 채널(error set)을 먼저 했고 R 채널
  (서비스 요구 · Layer)은 아직이다. 설계 원칙은 `project_direction.md` "0.5부터의 설계 원칙". tars-agent `40d3fb5`, cyber.nvim
  `2d204eb`(tree-sitter `9620fe3f` 동기화)까지 push.
- 작업 방식(0.5.5): 핵심 구현 1 에이전트 → 표준 모듈 4 에이전트(worktree 병렬) → Fable 5.2 리뷰 4회(사용자 요청, 회귀 둘을
  잡음). 병합 뒤 `behavior_test.zig`에 등록 안 된 테스트가 있었으니(json · time), 서브에이전트의 "통과" 보고는 등록을 따로 본다.
- 0.5.4 릴리스(2026-11-30): 태그 `0.5.4` → `fcbcedd5`, 빌드 `build-107-fcbcedd`, 에셋 15개, Latest. 노트 `docs/releases/0.5.4.md`.
  newtype(`type UserId(int)`, `.0`, `int(u)`, `with Ops[...]`), struct `Map` 키, private tuple 위치 초기화(F-237), tuple `use`
  임베딩 panic(F-238). 결정 `docs/decisions/project_branded_types.md`(연산자 기본 제공은 하지 않기로 함). tars-agent `c3e06b6`, cyber.nvim `b8c83ce`까지 push.
- 0.5.3 릴리스(2026-11-29): 태그 `0.5.3` → `0bf3828a`, 빌드 `build-97-0bf3828`, 에셋 15개. 노트 `docs/releases/0.5.3.md`.
  `?.`, `step_by`, `sort_by_key` · `max_by_key` · `min_by_key`, 병합 정렬, 슬라이스 원소 `==`, 시프트 우선순위, `Duration.format` 단위.
- 0.5.2 릴리스(2026-11-29): 태그 `0.5.2` → `694fb3c9`, 빌드 `build-69-694fb3c`, 에셋 15개.
  `0.4..0.5.1` 전체 코드 리뷰(`/code-review xhigh`)의 발견 15건과 재검토 발견을 고친 패치 릴리스. 노트 `docs/releases/0.5.2.md`.
  릴리스 커밋은 16단계 검증 rc=0 뒤 master에 push했다.
- tars-agent(`/Users/dp/Repository/tars-agent`): 0.5.3까지의 변경을 안내 두 판 · 스펙 · `docs/TODO.md`에 반영했고 `ad7951f`까지
  push했다(`step_by`, 슬라이스 `==`, `max`, `?.`, `Duration.format`).
- cyber.nvim: `exts/tree-sitter`의 `?.` 문법을 `task sync -- ~/Repository/cyberscript`로 가져와 `9b1affc`까지 push했다.

## 남은 작업

- [x] 리뷰 8번(2026-12-02, A안 사용자 결정): `?.`이 `&?T` · `&&?T`를 제자리에서 읽는다(`f96d3c2d`). 같이 찾은 F-257(`?.` 결과의
  빌림이 자리 빌림으로 판정되어 `n = none`이 통과, 해제된 값 읽기)을 `sema_borrow.borrowField2`에서 고쳤다.
- [x] 리뷰 10번(2026-12-02, A안 사용자 결정): 검사는 그대로, 문구가 `for`와 인덱스 순회를 안내(`b6fa368e`). 예제에서 자주 걸리면
  값 지역을 도는 `for`가 머리를 복사하는 B안을 다시 본다.
- [ ] effect 시스템 R 채널(서비스 요구와 Layer 공급, effect.ts의 `R`): 지금은 서비스 trait + `Env` struct 관용구(A안)로 된다.
  암시적 context 파라미터(B안)는 error set의 합 · 다형성 규칙을 다시 쓰는 방향. 설계 문서 없음(대화에서 A · B · C · D안 비교).
- [x] error set 남은 것(2026-12-02, 위 "현재 상태" 첫 항목): 모두 처리. 남은 한계: `#[bind]` 함수 값 · trait 경로 · 결과를 버리는
  호출은 이름 미검사, 바깥 `scope`를 안쪽 `scope` · `try` 안에서 떠나는 탈출은 열린 `error`, `Scope.start(&&s, ...)` 정적 호출은
  보수적으로 열린 결과, 본문에 `!`가 있는 식 람다는 열린 `!U`(`!`들의 집합 합은 추론 안 함), 파라미터 반공변은 열지 않음,
  `io.StrReader.read`는 열린 `!int`(`EndOfFile`뿐이지만 io 집합이 없음), tree-sitter는 중첩 제네릭 안 `A!%T`를 식으로 읽음.
- [x] cyber.nvim: `exts/tree-sitter` 문법(타입 자리의 `E!%T`)을 sync했다(2026-12-02, cyber.nvim `3e58619`, push 안 함).
- [ ] tars-agent: 능력(capability) 결과에 닫힌 집합을 줄지(그쪽 `docs/TODO.md` "cyber 0.5.4 뒤 변경").
- [x] F-239(2026-12-01): 람다와 함수 타입은 빌림 · 빌림 컨테이너를 반환할 수 없다(A안, 사용자 결정). 람다 본문 검사가 없었고
  함수 값 호출 결과가 인자에 묶이지 않았다. `scope`를 람다 · 함수 타입으로 넓히는 B안은 쓰임이 생기면 다시 본다.
- [x] F-240(2026-12-01): 관리 값이 없는 전역은 `&&`로 빌려준다(`G.inc()`, `bump(&&G)`), 관리 값을 가진 전역은 이유 · 우회법
  문구(A안, 사용자 결정).
- [x] F-241(2026-12-01): 캡처 · 전역 `^T`의 배타 빌림(숨은 지역), `&&T`의 `p.*` 읽기, 값 receiver를 빌림으로 호출(복사).
- [x] 오류 문구의 `&>T` 표기를 `&&T`로(사용자 결정), 빌림의 빌림은 `&(&int)`.
- [x] F-242(2026-12-01): `#var x T = e`가 표기 타입 적용, `#a, b := 1, 2`는 차례로 선언(사용자 결정: 구조분해가 아닌 단순
  선언 둘), 컴파일 타임 대입은 뜻이 통하는 오류.
- [x] F-243(2026-12-01): `Map[Object, V]`의 해시를 대상 주소로.
- [x] F-244(2026-12-01): 목록 안 한 줄 본문 뒤 `,`는 언제나 본문을 끝냄(파서 `list_depth`, A안). 호출 이름 인자(`f(n: 1)`)는
  sema가 'Unsupported named args.'다(파서만 받음).
- [x] F-245(2026-12-01): 다중 대입도 버퍼 재사용(`project_last_use.md` "다중 대입").
- [x] F-246(2026-12-01): `time.parse_duration` 소수를 자릿수 제한 없이 정확히.
- [x] 0.5.2 리뷰에서 보았으나 고치지 않은 것(`docs/releases/0.5.2.md` 끝 문단): 2026-12-01에 위 F-239 ~ F-246으로 모두 고쳤다.
- [ ] numpy 같은 배열 모듈(0.6 후보, 조사만 함): `docs/decisions/project_std_ndarray_todo.md`의 "정할 것"(용도 · 차원 · BLAS ·
  이름)을 사용자에게 먼저 묻고, 네 언어(numpy · Rust `ndarray` · Zig · Nim `Arraymancer`) 비교 문서 뒤 구현. `random`의 가중치
  선택 · 비복원 추출도 그때 다시 본다.
- [x] 시프트 우선순위(2026-12-02): 비트 연산 전부를 Python 순서로 내렸다(위 "현재 상태").
- [ ] `Span`(`v[..]`)의 빌림 순회(`for v[..] |&e|`)가 없다('`[&]R` can not be iterated by borrow.'). 복사할 수 없는 원소의
  vector `[N]R`을 돌려면 인덱스로 `&v[i]`를 쓴다.
- [ ] F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판을 더한다.
- [x] tars-agent: 세션 허용 목록에 `random`을 열었다(2026-12-02, 그쪽 ADR 0032).
- [ ] 예제: karan Classic Algorithms 네 개를 서브에이전트(worktree)로 마쳤다(2026-11-29): `collatz.cy`, `sieve.cy`,
  `closest_pair.cy`(내장 `sort`를 안정 병합 정렬로, `math.is_finite`), `sorting.cy`(슬라이스 `clone()`, 함수 템플릿 호출 오류
  문구). 다음 범주(Data Structures 등)는 사용자에게 확인한다. `sort(less)`의 안정 정렬 약속은 사용자가 확인했다
  (`project_merge_sort.md`).
- [x] Classic Algorithms 예제의 제안을 사용자 승인("ok them all")으로 네 서브에이전트가 구현했다(2026-11-29): `Range.step_by`
  (`project_range_step.md`), `Array +=` · `Slice <<` · `Slice.ensure_cap` · `Span.to_slice`(`project_collection_append_cap.md`),
  목록 `==`의 원소 비교 · `max` · `min` · `max_by_key` · `min_by_key` · 제너레이터 `collect`(`project_slice_eq.md`),
  `Duration.format` 단위 자동 · `Duration.round` · `json.is_finite` 제거 · `var` 힌트(`project_duration_format.md`),
  `?.`(`project_optional_chaining.md`). tars-agent `ad7951f`, cyber.nvim `9b1affc`(문법 sync).
- [ ] 사용자 확인 전: `?.` 결정(대입 금지, option 아닌 왼쪽은 컴파일 오류, `opt?[i]` 없음, `collatz.cy`가 `MaxOdd` 대신 `?.`)과
  요청 밖에서 더한 `Duration.round(m)`.
- [ ] 그 작업에서 나온 남은 것: (`Map` · `HashMap`의 `==`는 2026-12-01 항목 비교로 바꿈, 사용자 결정), 백틱 메서드 호출
  ``a.`<`(b)`` panic은 F-247로 고쳤다(`95bc3b0d`), `xs == {}`가 'Expected a target type or at least one element.',
  `Slice == Span` 섞기 불가, `==` 없는 원소 오류 사슬이 선언 줄을 가리킴, 내려가는 범위의 `step_by`는 `for` 머리에서만,
  `step_by` 루프가 `while`보다 약 3% 느림, `?.` 뒤 LSP 완성 미확인, `Duration.truncate` 없음.
- 사용자 확인 전: 세션 뒤 입력의 같은 시그니처 메서드를 교체하지 않고 오류로 한 것과 `@deinit` · `@copy` · `@clone` · `@send`
  거절(`project_session_methods.md` 규칙 3 · 5).
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터를 슬라이스로 모으는 `collect` 류, 슬라이스 `map`, 튜플 분해
  (`q, r := divmod(...)`), 고정 배열 `[N]T`의 메서드는 `F[..]`를 거친다, `[]T`를 `[&]T` 인자로 넘기려면 `.span()`, 식 안의 옵션
  풀기(`?.`는 계획만), 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`에 사례를 더한다).
- 그 밖에 남은 것: `deny_ffi`의 호스트 계약 · tars-agent `cfg.deny_ffi`(`project_deny_ffi.md` "남은 것"), 런타임 안쪽의
  `catch fatal()`, 키 단위 raw 입력(넣는다면 `project_std_stdin.md` 결정 11), wasm의 `File.write`, 제네릭 함수 · 지역에 담은
  `&&h`는 여전히 아무 지역을 가리킨다고 본다(`project_borrow_model.md` 끝 절), `os.cmd`의 Windows 실행 확인.

---

# 2026-12-06에 줄이면서 옮긴 원문 (0.5.7 ~ 0.5.10 뒤)

당시 `HANDOFF.md` 전체를 그대로 옮겼다. 오래 쓸 요령은 `docs/dev-notes.md`로도 옮겼다.

## 0.5.10 릴리스 (2026-12-06)

- [x] 태그 `0.5.10` → `c2e4dbd0`, `build-286-c2e4dbd`, 에셋 15개, 본문 업로드. 노트 `docs/releases/0.5.10.md`, 과정은
  `docs/decisions/project_fork_release_ci.md`. `unreleased.md`는 비웠다.
- [x] cyber.nvim `07cdc30`(문법 동기화 `e6ed7336`, checkhealth 0.5.10), tars-agent `ed12654`(TODO 61행을 0.5.10 릴리스로).
  둘 다 push했다.

## 성능 점검 (2026-12-06)

결정 문서 `docs/decisions/project_startup_compile_cost.md`(측정 방법 · 표 · 남은 후보). 0.4.3 대비 본문 실행은 같고 시작 ·
컴파일이 늘어 있었다(`use os` + `print(1)` 9.2 → 17.8 ms).

- [x] `f5addab4` 측정 기록. `0a5eb985` `ArgBorrows`를 인자 수만큼. `c2fb6f3a` 토큰 배열 미리 잡기.
- [x] `98a76dea` core · std 함수 본문을 닿을 때만 검사 · 생성(`Chunk.lazy_bodies`, `FuncInfo.reached`,
  `compiler.semaReachedFuncs` · `unreachFailed` · `forgetCode`, C API `cl_mod_lazy_bodies`). `use os` + `print(1)` 9.8 ms,
  벤치는 0.4.3과 0~8% 안. Fable 리뷰 두 번 반영(세션 실패 경로 세 건). 전체 bt · lt(Debug · ReleaseSafe) · cli · trace rc=0,
  예제 65개 출력 같음.
- [x] Linux(aarch64 docker, Debug · ReleaseSafe): behavior 1248 + Zig 12, lib 202, cli 16, trace 18 모두 통과. Windows(실기기,
  Debug · ReleaseSafe): behavior 1247 · lib 202 통과, "Stack traces."만 실패(교차 빌드라 기대 출력에 Mac 빌드 경로가 박힘,
  출력 내용은 같다). 새 테스트 "Every body of the standard modules compiles."는 Windows에서 `libc`를 뺀다(그곳에서 로드되지
  않는 모듈, 기존 테스트도 뺀다).
- 교차 시험 요령: `zig build build-test -Dtarget=... -Dcpu=baseline [-Doptimize=ReleaseSafe] -p <dir>`로 테스트 바이너리
  넷(behavior · lib · cli · trace)을 만들어 저장소 루트에서 직접 실행한다. Linux docker는 저장소를 같은 절대 경로로 마운트하고
  (경로가 박힌 기대 출력), `zig cc -target aarch64-linux-gnu -shared`로 만든 `test_lib.so`를 `src/test/ffi/test_lib.so`
  위에 읽기 전용으로 마운트한다(저장소의 것은 x86-64). Windows는 `git ls-files src examples README.md docs`를 tar로 보낸다.
  tar는 `COPYFILE_DISABLE=1`로 만든다. 빼면 macOS가 `._file.txt`를 끼워 넣어 `modules/os.cy`의 디렉터리 항목 수가 틀린다.
- [x] `initBindLib`의 TinyCC: 표준 모듈 extern은 닿을 때 묶고, 흔한 서명은 Zig 트램펄린(`src/builtins/ffi_tramp.zig`)으로
  TinyCC 없이 묶는다. `use os` + `print(1)` 9.6 → 8.6 ms. 결정 문서 "3번 `initBindLib`".
- [ ] 남은 후보: core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`. 벤치에 시작 비용 · 새 기능(`Map` · `json` · `regex` · `spawn`) 벤치 추가.
- [ ] tars-agent `docs/TODO.md` 61행 끝에 이번 변경을 덧붙였다(커밋 안 함, 지시 대기).
- 측정 요령: 태그 worktree를 scratchpad에 만들고 `zig build cli -Doptimize=ReleaseSafe -p <dir>`, `hyperfine -N`. 프로파일은
  `-Dstrip=false` 빌드를 `xctrace record --template 'Time Profiler' --all-processes` 중에 500번 돌리고 time-profile 표를
  집계한다(1 ms 샘플 = 실행당 ms).

## 지금 하던 일: karan Networking 범주 (2026-12-05)

결정(사용자 2026-12-04 · 05): `net`은 libc · ws2_32 위의 Cyber로, `http` 모듈을 두고 `os.fetch_url`은 없앰, 예제 넷 =
whois · port scanner · site checker · IP→국가 조회. 결정 문서 `docs/decisions/project_net.md`(끝의 "예제가 드러낸 빈 곳"),
`project_spawn_result_ownership.md`("슬라이스와 레코드 보내기").

- [x] `f8de4bbc` 대기열 spawn마다 작업자, 비ASCII 문자열 send. `b55105d7` `http` 모듈, `os.fetch_url` 제거.
- [x] `56f0fe1c` · `e41e0034` `examples/whois.cy`. `9115dc72` 슬라이스 · 레코드 send. `f6b1b773` 상수를 옵션 자리에.
  `b0bac852` `Listener.set_timeout` · `split_host_port` · `HostPort`.
- [x] `987a7ca3` `examples/port_scanner.cy` + 리뷰가 끌어낸 것: 기다리는 스레드는 CPU 몫에서 빠짐(`src/worker.zig`
  `enterBlocking` · `exitBlocking` · `MaxBlockedWorkers=256`, 공개 `c.blocking_begin()` · `c.blocking_end()`, `net` 소켓 ·
  `http` · `time.sleep`에 표시), `xs[i] op= y`가 원소의 `op=` 메서드 호출(`src/sema_assign.zig` index 갈래,
  `sema_call.semaOpAssignMethodOn(need_place)`), `str.from_utf8_lossy` · `str.escape()`, `io.Scanner`가 `os.File` · `Conn`에
  컴파일되게(끝은 `read`가 0, `StrReader`도), `Conn with io.Reader`, `next_line(limit)` · `next(fn, limit)`(여분 1바이트 버퍼,
  부분 줄 뒤 오류는 다음 호출), `net.resolve(host, {family})` · `net.Family`. Mac 전체 bt · lt rc=0, Linux(1 CPU 포함) ·
  Windows에서 새 테스트와 예제 rc=0. Fable 리뷰 두 번 반영.
- [ ] 다음: site checker 예제(URL 목록을 `http`로 병렬 점검, 상태 · 시간 · 리다이렉트). 그다음 IP→국가 조회. 각각
  오프라인 데모(가짜 서버, `net.listen('127.0.0.1', 0)` + `spawn`), docs.md 절, compileCase, README 줄, unreleased 절,
  Fable 리뷰, 마찰은 언어 · std에서 고침. 새 std 모듈이면 Rust · Zig · Nim · Python · Go 먼저 비교.
- [x] 여기까지를 0.5.9로 릴리스했다(2026-12-05, 아래 "현재 상태").
- [ ] Networking 끝나면 worktree에서 16단계 verify(`src/tools/verify.sh`), 그 뒤 이 파일 갱신.
- [ ] tars-agent `docs/TODO.md` 60행 "cyber 0.5.8 뒤 변경"에 0.5.9의 변경을 적었다(컴파일 타임 평가 · `^T` 순환 탐지까지,
  커밋 안 함, 지시 대기).
- 남은 한계(`project_net.md`): `connect`가 숫자 주소에도 `getaddrinfo`, `os.parse_args`가 모르는 옵션을 `rest`에 넣음, `f(?T)` · `f(T)` 겹쳐 싣기에 상수는 모호, send 도중 panic 누수,
  세 레코드 넘는 상호 재귀 send, Listener RST 경쟁, fiber와 소켓 연동(이벤트 루프) 없음, `if` 식의 옵션 캡처 없음.

시험 요령(Networking):
- Windows: `es@192.168.219.111`, 키 `~/.ssh/id_ed25519_godot`. 늘 켜져 있지 않으니 필요하면 사용자에게 켜 달라고 한다.
  scratchpad의 `wintest.sh`가 교차 빌드 · 전송 · 파일별 `timeout 120` 실행을 한다(zsh에서는 파일 목록을 `${=T}`로).
  scratchpad가 지워졌으면 다시 만든다: `zig build cli -Dtarget=x86_64-windows-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>`,
  `bin`과 `src/test` · `examples`를 tar로 보내 `~/cytest`에서 `./bin/cyber.exe`.
- Linux: `zig build cli -Dtarget=aarch64-linux-gnu -Dcpu=baseline -Doptimize=ReleaseSafe -p <dir>` 뒤
  `docker run --rm [--cpuset-cpus=0] -v <dir>:/cy -v $PWD:/src -w /src debian:trixie-slim` 안에서 `timeout`으로.
- core.cy를 고치면 panic 테스트의 `core:N`이 밀린다. HEAD core.cy와 difflib 줄 대응으로 고치는 스크립트를 쓰면 빠르다(같은
  줄이 여러 번 나오면 가까운 줄 찾기는 틀린다).
- `net`은 builtin 모듈이 아니라 `@` 내장을 못 부른다(`markBuiltinModule`은 `src/builtins`·`src/std/*.zig` 바인드 모듈만).

## 현재 상태

- 최근 릴리스 0.5.9(2026-12-05, 태그 `2e698da0`, `build-269-2e698da`, 에셋 15개, Latest). 노트 `docs/releases/0.5.9.md`.
  Files · Networking 범주(`net` · `http` 모듈, `os` 파일 다루기, `Set[T]`, `spawn`의 슬라이스 · 레코드, 기다리는 작업자),
  컴파일 타임 평가 고침(F-267 ~ F-272), `^T` 순환 탐지(F-43). 릴리스 커밋 뒤 CI 실패로 태그를 두 번 옮겼고, 그 과정에서
  `errno`가 메인 스레드 것만 읽히던 버그를 찾아 고쳤다(`lc.errno()`, `project_fork_release_ci.md` 0.5.9 항목).
  macOS x64 Debug job이 한 번 42분 멈춘 원인은 모른다(재실행은 통과).
  Windows 실기기에서 0.5.8 뒤 테스트 · 예제 60개와 `errno` 관련 7개 통과.
- 이전 릴리스 0.5.8(2026-12-04, 태그 `e000d5b2`, `build-222-e000d5b`). 노트 `docs/releases/0.5.8.md`.
  예제 범주(Text · Classes · Data Structures · Graph)가 끌어낸 언어 · std 개선, 맵 자리(`m[k]`, `get_or_put`), 유니코드
  대소문자, `Heap[T]`, `print`의 빌림, 빌림 검사 구멍 수정, 전역 · `^` 자리의 실행 시간 배타성 검사
  (`project_alias_exclusivity.md`), 전역 초기화 복사. 깨지는 변경은 노트의 "호환성". 릴리스 run은 arm64 미배정 재시도
  둘째에 성공(`project_fork_release_ci.md`).
- master와 origin이 같다(0.5.9 기록 커밋까지 push). `docs/releases/unreleased.md`는 머리말만. 마지막 전체 verify는
  `2e698da0`에서 16단계 모두 rc=0(2026-12-05).
- 구현 하나마다 Fable 서브에이전트 코드 리뷰 → 반영 → 커밋(사용자 지시 2026-12-04).
- 다른 저장소:
  - cyber.nvim: `47b490a` checkhealth 최소 버전 0.5.8까지(0.5.9는 새 문법 · 서버 기능이 없어 올리지 않음).
  - tars-agent: `cc1d2ea`(cyber 0.5.8로 옮김, push 안 함).

## 남은 작업

- [x] tars-agent를 cyber 0.5.8로 옮기기(2026-12-04, `cc1d2ea`): s1 52개, 교차 빌드, 안내 22개 CLI · 세션 통과.
  안내의 `^Map` 정렬 조각을 `counts.*[w] = ...`로 고쳤다. agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서
  'Cannot persist local `c` of borrow type ...'로 거부된다. CLI 안내라 두었지만 세션 겸용으로 바꿀지 볼 만하다.

- [ ] tars-agent: 능력(capability) 결과에 닫힌 집합을 줄지(그쪽 `docs/TODO.md` "cyber 0.5.4 뒤 변경").
- [ ] effect 시스템 R 채널(서비스 요구와 Layer 공급): 지금은 서비스 trait + `Env` struct 관용구(A안). 암시적 context
  파라미터(B안)는 error set의 합 · 다형성 규칙을 다시 쓰는 방향. 설계 문서 없음.
- [ ] numpy 같은 배열 모듈(0.6 후보): `project_std_ndarray_todo.md`의 "정할 것"을 사용자에게 먼저 묻고, 네 언어 비교 문서 뒤 구현.
  `random`의 가중치 선택 · 비복원 추출도 그때.
- [ ] `Span`의 빌림 순회(`for v[..] |&e|`)가 없다. 지금은 인덱스로 `&v[i]`.
- [ ] F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판.
- [ ] 예제: karan Classic Algorithms 네 개는 끝(2026-11-29). Data Structures의 역색인(`examples/inverted_index.cy`)은 끝(2026-12-03,
  유니코드 `lower` · `upper`, `Dir.walk`, `m[k]` 자리 · `get_or_put`, `str.count(needle)`을 끌어냄). Graph 넷(`connected` · `shortest_path` · `spanning_tree` · `euler_path`)도 끝
  (2026-12-03, core `Heap[T]`와 trait 제약 오류 문구를 끌어냄). 다음은 Text 범주(사용자 결정 2026-12-03): Pig Latin, 모음 · 낱말
  세기, 회문, Caesar · Vigenère 암호, regex 질의 도구 등. 첫 마찰(룬 분류, `str(runes)`, 인자 없는 `split()`)은 끝
  (`project_rune_class.md`). 둘째 마찰(`str(r32)`가 룬의 글자, `is_rune` · `len_utf8`, `\u{H..}`, `[]T` · `Array` · `[N]T`를
  `[&]T` 인자로 그대로)도 끝(`project_rune_class.md` 후속, `project_span_arg.md`). Text 일곱(reverse, pig_latin,
  vowels, palindrome, word_count, ciphers, regex_query)은 examples/에 들어갔다(2026-12-03). 다음은 Classes 범주(사용자 결정
  2026-12-04): 초안 다섯(shapes, vending_machine, matrix, family_tree, library)이 만든 마찰 중 여러 인덱스 `m[r, c]`와 함수 안
  `const`(사용자 결정, `project_index_multi.md` · `project_const_local.md`), `?^Dyn` 반환, 옵션 `== none`, 식 안 맨 `return`,
  `[N]T.to_slice`, 임시 `^Dyn` 메서드 호출 누수는 고쳤다. Classes 다섯은 examples/에 들어갔다(2026-12-04,
  `711d6fe9`), 사용자 지시("우아하게, Pythonic하지 않게")로 다듬고 Fable 리뷰를 반영(`E.from_name`, 키워드 case,
  시간 타입 `Display`, `project_enum_from_name.md`). 리뷰가 낸 std 후보(`split_once`, `first()` · `get(i)`, enum 값의
  `name()`, `strip_prefix`, `count(pred)`)는 정하지 않았다(같은 문서 끝). karan Data Structures는 역색인 하나뿐이라 고전
  자료구조 다섯(linked_list, binary_tree, trie, lru_cache, ring_buffer)을 더했다(사용자 결정 2026-12-04,
  `project_print_view.md`, Fable 리뷰 반영). Files 범주(사용자 결정 2026-12-04, `project_os_files.md` 결정 1~12)는 끝:
  std에 `os.read_dir` · `rename` · `rename_new` · `copy_file` · `OpenMode.append` · `append_file` · `create_dir_all` ·
  `remove_dir_all` · `temp_dir` · `make_temp_dir` · `set_file_mtime` · `FileInfo.device`, 예제 셋(copy_tree, bulk_rename,
  dup_finder). 하며 고친 결함: F-263 ~ F-266(빈 span, `[N]T` 끝 조각, NUL 바늘 `str.index`), `parse_args` 빈 인자,
  `str.split` 끝 빈 조각(깨지는 변경), wasm32 `set_file_mtime`. 결정 대기: `project_os_files.md` 끝 "예제가 드러낸 다음 후보"
  (`!else` void 블록, `Walker.skip`, `Set`, chmod · symlink · `link_info`, 바이트 크기 포매터, enum 이름, `parse_args` `--`,
  `main` 오류 trace, `Wyhash.update` 속도, wasi의 `os`). 사용자에게 묻고, 다음 범주도 묻는다.
- [ ] tars-agent `docs/TODO.md`에 "cyber 0.5.8 뒤 변경" 열린 항목을 썼다(커밋 안 함, 지시 대기).
- 빌림 검사 구멍(리뷰에서 확인, 예전부터 있던 것, `project_print_view.md`): 한 호출의 빌림과 이동(`two(&m, move m)`)은 고쳤다
  (2026-12-04, 4절, Fable 리뷰 반영: 필드 단위, `==` · 리터럴, 중첩 `&&`, `&Dyn`). 전역이나 `^` 뒤의 자리를 빌린 채 다른
  이름으로 바꾸는 구멍(5절)은 실행 시간 배타성 검사로 막았다(사용자 결정, 2026-12-04, `project_alias_exclusivity.md`,
  `src/sema_alias.zig`). 남은 것: 지역에 담은 빌림(`r := &h.xs`)과 `scope` 반환 빌림은 그 문장 동안만 적힌다(결정 문서 "남은 구멍").
- [x] 매뉴얼 보강: 지난 예제 서른셋의 규칙 · 패턴 · 이디엄을 `docs/docs.md`에 채움(2026-12-03, unreleased.md "매뉴얼 보강").
  새 예제는 위 규칙대로 그때그때. 하다 드러난 마찰은 아래 "결정 대기: 매뉴얼에서 드러난 마찰".
- [ ] 매뉴얼에서 드러난 마찰(사용자 결정 2026-12-03, 모두 권장안): `!else none` · `else none`의 `?T` 추론(끝,
  `project_none_default.md`), 예제의 숨은 `os.now` · `os.sleep`을 `time`으로(끝), `[N]T`에 슬라이스 읽기 메서드
  (`contains` · `join` 등) 직접 추가(끝), enum `E.cases()` 추가(끝, `project_enum_cases.md`). `-0.0` 출력은 묻지 않음. `str(enum)`은 보간과 같게(끝). 남은 것: 컴파일 타임 `#for` 순회는 `switch` 안에서만.
- `G.get_or_put(...)`의 인자 검사(`sema_move.mayRunScript`)는 템플릿 타입 메서드가 사용자 hash · `==`를 부르는 길을 보지
  않는다(사용자 결정 2026-12-03, 한계로 둠, `project_map_place.md` 9번).
- `Dir.walk`·맵 남은 것: F-258(aarch64 linux `O_DIRECTORY`), walk의 정렬 · 깊이 제한 · `skip_dir` 없음, Windows 미실행
  (`project_os_walk.md` 한계). `m[k]` 자리는 키가 있어야 함(`get_or_put` 사용), Rust `Entry`식 "있었는지" 없음. `\w+`는
  `Windows는`을 한 낱말로 읽는다(예제 질의에서 드러남, 형태소 분리는 범위 밖).
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 원래부터 빠진 절이 스물 남짓(Hello World, Integer overflow, String comparison, `@init`
  계열, Newtypes, OS errors 등). 목차 파서(`doc_cli.zig`)는 제목만 보므로 동작에는 영향이 없다.
- 작은 남은 것: `xs == {}`가 'Expected a target type or at least one element.', `Slice == Span` 섞기 불가, `==` 없는 원소 오류
  사슬이 선언 줄을 가리킴, 내려가는 범위의 `step_by`는 `for` 머리에서만, `step_by` 루프가 `while`보다 약 3% 느림, `?.` 뒤 LSP
  완성 미확인, `Duration.truncate` 없음.
- error set 남은 한계: `#[bind]` 함수 값 · trait 경로 · 결과를 버리는 호출은 이름 미검사, 바깥 `scope`를 안쪽 `scope` · `try`
  안에서 떠나는 탈출은 열린 `error`, `Scope.start(&&s, ...)` 정적 호출은 열린 결과, 본문에 `!`가 있는 식 람다는 열린 `!U`,
  파라미터 반공변 없음, `io.StrReader.read`는 열린 `!int`, tree-sitter는 중첩 제네릭 안 `A!%T`를 식으로 읽음.
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터 안 `for xs |x|:` 너머 `yield`(문구만 고침, B안은 머리 복사), 제너레이터를
  슬라이스로 모으는 `collect` 류, 슬라이스 `map`, 튜플 분해(`q, r := divmod(...)`), 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).
- 그 밖에: `deny_ffi`의 호스트 계약 · tars-agent `cfg.deny_ffi`(`project_deny_ffi.md`), 런타임 안쪽의 `catch fatal()`, 키 단위
  raw 입력(`project_std_stdin.md` 결정 11), wasm의 `File.write`, 제네릭 함수 · 지역에 담은 `&&h`(`project_borrow_model.md` 끝 절),
  `os.cmd`의 Windows 실행 확인.

## 예제 작업 규칙

- 걸리는 곳을 우회하지 말고 언어 · std를 고친다. 언어 결정이 갈리면 권고를 붙여 AskUserQuestion으로 묻는다.
- 예제마다 매뉴얼(`docs/docs.md`)에 그 예제의 규칙 · 코드 패턴 · 이디엄을 해당 절에 짧은 예와 함께 더한다. 사용자가 매뉴얼로
  언어를 배우고 있어 예가 풍부하고 다양할수록 좋다(2026-12-03).
- 예제마다: `src/behavior_test.zig` 끝의 `compileCase("../examples/<이름>.cy")`, `examples/README.md` 한 줄, `unreleased.md` 절,
  tars-agent `docs/TODO.md`의 cyber 변경 항목(사용자 영향 변경만), 가능하면 Python 참조 구현과 대조.
- 예제 확인: `task test:behavior FILTER=<이름>.cy`가 `Compile.`의 그 예제도 컴파일한다(`FILTER=Compile.`은 전부). 통과한
  실행에도 붙는 `failed command:` 줄은 Zig 0.17.1 빌드 러너 버그다(rc=0이면 통과, `docs/build.md`).
- `cyber fmt <파일>`은 구조체 리터럴을 `name = 'x'`로 바꾸니 예제에 돌리지 않는다.
- `random`의 같은 시드 수열은 매뉴얼의 약속이다. `src/std/random.zig`의 알고리즘을 바꾸면 `src/test/modules/random.cy` 기준값이
  깨지고, 바꾼다면 릴리스 노트 호환성 절에 적는다.

## 알려진 한계

원문 목록(템플릿 · 이동 · 컴파일 타임 · `time` 세부 등)은 보관 파일의 "알려진 한계" 절, 대부분 해당 결정 문서에도 있다.

- 이동: `and` · `or`의 오른쪽, `?else` · `!else`의 기본값 · 블록, `while` 조건식, 하위 블록의 `move` · `meta.consume`은 바깥 변수를
  옮기지 못한다. `g := f(move g)`는 '`g` is no longer alive in this scope.'(`t := f(move g)` 뒤 `g := move t`). `project_last_use.md`.
- 최상위 `#x := ...`는 뒤의 최상위 실행문에서 못 쓴다. 보간 안의 보간 없음. 변수에 담은 `FnTuple`로는 빌림을 못 넘긴다.
- std: `regex` · `peg` · `time`의 받지 않는 문법 · 기능은 각 결정 문서. 시간대 DB를 내장하지 않아 Windows · wasm에서
  `time.zone(name)` · `time.local()`은 `error.NotFound`. `json`은 17자리 넘는 소수를 근사(`exact`면 원문).
- 실행으로 확인하지 못한 경로: Windows `FallbackReadLine`, `os.cmd`(교차 컴파일만), Windows OS 오류 이름 매핑.

## 작업 방식

- 순서: scratchpad 재현 → 수정 → Debug CLI 확인(`zig build cli -p <scratchpad>/dbg`) → 회귀 테스트 → 문서 → 16단계 검증 → 커밋.
- 검증: `src/tools/verify.sh [로그 디렉터리]`(`task verify`, 약 10분, 기본 로그 `zig-out/verify/`). 14단계는 `docs/api.json` 낡음,
  15단계는 REPL에 줄을 파이프로, 16단계는 스크립트 stdin 파이프 검사(옛 기록의 "14단계" · "15단계 검증"은 그때의 단계 수).
  `run_in_background`로 돌리고 완료 알림 뒤 `rc=`를 확인하고 커밋한다(`tail`만 보지 않는다). 도는 동안 `src/`를 고치지 않는다
  (고쳤으면 죽이고 다시). 다른 작업을 이어 가려면 git worktree에서 돌리고 끝나면 `git worktree remove`.
  13 ~ 16단계는 ReleaseSafe CLI를 쓰고 끝에 Debug CLI를 다시 빌드한다. 전에는 ReleaseSafe가 남아 그 뒤의 누수 확인이
  ('unreleased refcount' 없음) 아무것도 보지 못했다(2026-12-04). 누수 확인 전 `stat -f %z zig-out/bin/cyber`가 약 20MB(Debug)인지 본다(ReleaseSafe는 약 5MB).
- 서브에이전트의 "통과" 보고는 `behavior_test.zig` 등록을 따로 본다(0.5.5 병합 뒤 json · time 테스트가 빠져 있었다).
- worktree 에이전트를 병렬로 띄울 때 Debug CLI 경로를 에이전트마다 다르게 준다(`<scratchpad>/dbg`를 같이 써서 내 빌드가 덮인 적 있음,
  2026-12-01). 에이전트에게는 공유 문서(`unreleased.md` · 결정 문서 · `docs.md`)를 고치지 말고 문단을 보고하게 하면 병합이 깨끗하다.
- 커밋은 의미 있는 diff면 묻지 않고 한다. push · 태그 · 릴리스는 사용자 지시 때만. `gh`는 `-R soomtong/cyber`.
- 사용자에게 보이는 변경은 같은 커밋에서 `unreleased.md`에, 언어 규칙이면 `docs/docs.md`에도. 설계 결정은 `docs/decisions/`,
  발견 이슈는 findings register에. 문서는 한국어, `**` 금지. 전체 `zig fmt` 금지(바꾼 줄만).
- 사용자 영향 변경은 tars-agent 프롬프트(`prompt/cyber-subset.md` · `.en.md`) · `docs/TODO.md`에도 반영한다. 그 저장소는 다른 세션이
  동시에 고칠 수 있으니 쓰기 전에 `git status`를 보고, 커밋은 지시 때만.
- core.cy 앞부분을 바꾸면 panic 테스트 trace 줄이 밀린다: `rg -ln 'core:[0-9]+' src/test`의 파일마다 Debug CLI 출력의 `core:줄:열`로
  바꾼다. `random.cy`의 줄이 밀리면 `modules/random_empty_range_panic.cy`도.

## 릴리스

1. 버전 세 곳: `build.zig` · `build.zig.zon` · `install.sh`.
2. `unreleased.md` → `docs/releases/<v>.md`(요약 · 호환성 절을 새로 쓴다), `unreleased.md`는 머리말만 남긴다.
3. 16단계 검증 rc=0 → master push → 그 Latest Build가 끝난 뒤 annotated 태그 push(같이 올리면 `concurrency: latest`로 한쪽이 취소).
   로컬 verify는 wasm3 · wasi CLI 빌드 · msvc `-Dffi=false` · Linux 스레드를 덮지 않는다. 릴리스 커밋 전에 master를 push해 CI를
   한 바퀴 통과시키면 태그를 옮길 일이 준다(0.5.9).
4. 릴리스 run 확인(`gh run list`), `gh release edit <v> --notes-file docs/releases/<v>.md --latest`. Latest는 `gh release list`로 본다.
5. `install.sh <v>`를 scratchpad에 설치해 버전 문자열 · `cyber-lsp initialize` · 예제 하나 확인.
6. 노트에 태그 커밋 · 빌드 번호를 적어 커밋하고 `docs/decisions/project_fork_release_ci.md`에도 기록.
7. 새 문법 · 서버 기능이 든 릴리스면 cyber.nvim `lua/cyber/health.lua`의 `min_lsp_version`과 README `:checkhealth` 줄의 버전을
   올리고 `task test`.

- 재태깅 · macOS arm64 로컬 자산 업로드 · 러너 미배정 대응은 `project_fork_release_ci.md`.
- minor를 올릴 때(0.6.0 등)는 먼저 `<major>.<minor-1>` annotated 태그(예: `0.5`)를 마지막 이전 minor 릴리스 커밋에 찍어 push한다.
  CI 빌드 번호가 그 태그에서 센다(없으면 Setup 실패).

## 테스트 요령

- 클라우드 세션 컨테이너에는 Zig와 wasmtime이 없다. `pip install ziglang==0.17.1 wasmtime` 뒤 `ziglang` 패키지 안의 `zig`를 PATH에
  건다. Zig의 `git+https` 패키지 받기는 프록시에서 실패한다(`unable to discover remote git server capabilities`): `build.zig.zon`의
  두 패키지(translate-c, 그 안의 arocc)를 codeberg의 `/archive/<커밋>.tar.gz`로 받아 `zig-pkg/<zon의 hash 이름>/`에 푼다.
  `wasmtime run --dir=.::/ x.wasm`과 같은 일을 하는 Python `wasmtime`(`WasiConfig` · `preopen_dir`) 스크립트를 PATH에 두면
  `verify.sh` 9 ~ 12단계가 돈다.
- behavior 테스트는 `src/behavior_test.zig`에 `run.case`로 등록해야 돈다. 파일 끝에 `--cytest: pass` 꼬리. 새 파일을 만들기 전에
  같은 이름이 있는지 본다(덮어쓴 적 있음). 러너에 파일 필터가 없어 파일 하나는 Debug CLI로 돌린다(끝에 누수도 보고).
- 오류 테스트(`--cytest: error`): 기대 출력은 Debug CLI 출력에서 경로를 `@MainPath()`로 바꿔 만들고, 마지막 `--` 줄 뒤 줄바꿈
  없이 끝낸다(`perl -pi -e 'chomp if eof'`). 문구만 뽑기는 `rg -A4 "^(Compile|Parse)Error"`.
- lib 테스트 하나: `zig build lib-test -Dtest-filter="lib_test.await"`(필터는 하나만). 로그 끝 `failed command:`는 오류 테스트
  stderr 탓이니 종료 코드로 판정한다. sema를 건드리면 lib 테스트도 돌린다(`cy` 모듈 · `deny_raw_ptrs` 경로가 다르다).
- `spawn`을 쓰는 behavior 테스트는 wasm에서 뺀다(`if (!is_wasm)`). wasm behavior 테스트의 필터는 빌드 때 `-Dtest-filter`.
- ReleaseSafe는 해제된 메모리를 `0xaa`로 채운다. Debug · Fast만 통과한 것은 통과가 아니다. 누수는 테스트 실패다
  (`project_test_leak_checks.md`).
- 끝나지 않는 테스트는 결함일 수 있다. 탐침은 백그라운드로 띄우고 몇 초 뒤 `pgrep`으로 판정한다(포그라운드 `sleep`은 막혀 있다).
- 취소 탐침은 정상 경로의 `@deinit` 횟수와 비교한다(목록 리터럴은 임시 복사본을 만들고 버린다).
- 차분 시험(해당 std를 고치면 다시 돌리고 `0 differ`여야 한다):
  - regex: `python3 src/tools/regex_fuzz_gen.py <seed> 5000 <out.json>` 뒤 `cyber src/tools/regex_fuzz_run.cy <out.json>`.
    fixture는 `src/test/assets/regex-spec/README.md`(`convert.py`), Unicode 표는
    `cyber src/tools/gen_regex_unicode.cy <ucd 폴더> src/std/regex_unicode.zig`.
  - peg(`lua`에 `lpeg` · `re` 필요): `peg_fuzz_gen.py <seed> 4000` · `peg_fuzz_run.cy`. `rejected only here`는 LPeg가 보지 않는
    닿지 않는 규칙 · 대안의 검사.
  - time: `time_fuzz_gen.py <seed> 15000` · `time_fuzz_run.cy`, 시간대는 `time_zone_fuzz_gen.py <seed> 12000` ·
    `time_zone_fuzz_run.cy`(시스템 zoneinfo). TZif fixture는 `src/test/assets/time-zone/README.md`. TOON fixture는
    `src/test/assets/toon-spec/README.md`.
- 실패한 `t.eq`를 한 번에 다 보려면 `t.eq(`를 줄 번호를 받는 지역 함수로 바꾼 사본을 돌린다.
- `.cy`를 넓게 고치는 규칙 변경은 변경 전 CLI(worktree에서 `zig build cli -p <dir>`)와 새 CLI로 저장소의 `.cy`를 모두 돌려 첫 오류
  줄 · 종료 코드가 달라진 파일만 본다(behavior 러너는 샤드마다 첫 실패에서 멈춘다).
- 세션 탐침은 `cy.VM`으로 입력 목록을 한 세션에 eval하는 스크립트가 빠르다. LSP 탐침은 scratchpad의 JSON-RPC 클라이언트
  (Python, `Content-Length` 프레이밍)로 서버에 직접 보낸다.
- 벤치는 다른 프로세스가 CPU를 쓰는지 먼저 본다(tars-linux `services_test`, 종료 금지). 테스트와 동시에 돌리지 않는다.
- 도구: zsh는 `$files`를 단어로 나누지 않는다(`rg -l0 ... | xargs -0`). `cat >> /dev/null`을 섞으면 stdin을 기다려 멈춘다.
  macOS `head -n -3`은 없다(`sed '$d'`).

## 구현 함정

- wasm32: 값 칸은 8바이트, 포인터는 4바이트. 칸의 위 32비트는 쓰레기라 포인터로 쓸 때는 아래 절반만(F-140 · F-143). 구조체는
  4바이트 필드 둘을 한 칸에 담아 칸을 통째로 쓰면 옆 필드가 지워진다(F-156, `PtrSlot.ptr_hi`). native에서 스택 이동은
  `alloc.resize`가 제자리로 끝나 안 일어날 때가 많아 wasm 단계가 더 잘 잡는다. `@intFromPtr`는 `usize`라 `u64`에 넣을 때
  `@as(u64, ...)`. 스크립트 하나를 wasm에서: `zig build cli -Dtarget=wasm32-wasi -Doptimize=ReleaseSafe -p <dir>` 뒤 스크립트가
  있는 곳에서 `wasmtime run --dir=.::/ --dir=<repo>/zig-out/bin::/zig-out/bin <dir>/bin/cyber.wasm x.cy`.
- `Heap` · `Pool` 등 C 미러 구조체(`vm.h`)가 있는 타입에 필드를 더하면 오프셋 검사에 걸린다. 끝(`c` 뒤)에 두거나 전역으로 뺀다.
  VM 필드를 더하면 `ZVM padding` 빌드 실패(`VM.data`를 쓴다).
- opcode 추가: `vm.h` enum과 `vm.c` `JENTRY` 표 같은 위치, `bytecode.zig`의 enum · 길이 · 덤프 · opcode 수 테스트.
- 새 AST 노드: `ast.zig`의 enum · 타입 맵 · `src` · `pos` · `end` 다섯 곳 + 노드 수 테스트 + `cy.cy` 미러 + tree-sitter 코퍼스.
  tree-sitter 문법을 고치면 cyber.nvim에 sync(`project_tree_sitter.md`).
- IR 지역 id는 선언 문장 순서와 같아야 한다(`Expected next IR local to be N, got M.`). 람다 인자는 `pushProc`이 먼저.
- 템플릿 타입의 메서드는 쓰지 않아도 인스턴스마다 본문이 검사되는 경우가 있다(core 타입). 원소 타입에 따라 안 되는 메서드는
  `#[cond=...]`로 막는다. 호출 자리마다 달라지는 검사는 core의 `meta.error`가 아니라 sema 호출 경로에 둔다.
- 제네릭 함수 안 `#switch type.info(T)`에서 `return` 뒤의 `meta.error`는 늘 평가되어 오류다. `#else` 갈래에 두거나 판정을 비공개
  함수로 뺀다. 그 안의 `info.child == Display` 같은 비교는 `#if`로 쓴다.
- 정수 오버로드를 `float` 판 옆에 더하면 정수 인자가 암시적 변환으로 `float` 판에 먼저 맞는다. 제네릭 하나(`fn abs(x %T) -> T`)로.
- `+=` 경로에서 받는 쪽을 `semaExpr`로 읽으면 복사본에 append한다(이중 해제). `semaExprSkipSym`을 쓴다.
- `xs.append(xs.span())` · `self.sets.append(self.ops.span())`은 빌림 오류다(안전). 지역 사본(`ops := self.ops`)으로 우회한다.
- enum `with` 파싱에서 `parseImplDecls` 뒤에 줄을 한 번 더 소비하지 않는다. payload 없는 enum의 `with NoCopy`는 선언에서 막는다.
- 검사를 엄격히 하는 수정은 core.cy · std의 숨은 불일치를 드러낸다. 전체 테스트로 확인한다.
- core.cy는 `zig-out/bin/src/`에서 읽힌다. 고친 뒤 `zig build cli`를 다시 한다.
- `@ptr_init` 같은 `@` 함수는 builtin 모듈(`markBuiltinModule`, std `json` · `toon` 포함)만 쓴다. 구조체를 필드별로 만들 때는
  `var res T = undef` + `@ptr_init(*meta.access(res, name), v)`, `#for`로 펼친 본문은 `begin:` 블록으로 감싸 지역 이름이 겹치지 않게.
- 네이티브 함수가 `str` 인자를 받으면 `defer t.heap.destructStr(&s)`로 놓는다(안 하면 원본 버퍼가 샌다).
- `src/parser.zig`에서 지역 이름 `t`는 모듈 수준 `t`를 가려 컴파일 오류다(`tok` · `ty`).
- 무시된 신호(`SIG_IGN`)와 신호 mask는 exec를 넘어 자식에게 간다. Darwin의 `sigprocmask`는 프로세스 전체에 적용된다. 스레드 하나는
  `pthread_sigmask`, 파이프 하나는 `F_SETNOSIGPIPE`. 무시된 `SIGPIPE` 재현은 `sh -c 'trap "" PIPE; exec zig-out/bin/cyber x.cy'`.
- 옛 문서의 `sema.semaOwn` 같은 이름은 분할 전 것이다. `rg -n "fn semaOwn" src`로 찾는다(`project_sema_split.md`).
- 언어 메모: `Slice`의 `append` 등은 제자리, 새 목록은 `appended` · `+`. 값을 바꾸는 메서드는 `fn (&&T)`, 출력 매개변수는 `out &&T`
  (호출은 `&&x`), `^T`로 `&&` 메서드를 부를 때는 `r.*.m()`. `&T`로는 관리형이 아닌 필드만 쓴다. 비트 OR은 `||`, AND는 `&&`. 전역은
  `global g int = 5`. `var x = 0`은 문법 오류(`x := 0`). `os.parseArgs`는 `-name=value`만. `Map`의 개수는 `size()`.
  `out.* += fut.await()`는 await 전에 `out.*`를 읽는다. `!else`는 붙여 쓸 때만. `[]T` 복사는 크기가 바뀌기 전까지 원소를 공유한다(Go 꼴).

## 참고 위치

결정 문서 목록과 요지는 `MEMORY.md`. LSP 설계는 `docs/specs/2026-11-12-lsp-design.md`, C API는 `src/include/cyber.h`.
