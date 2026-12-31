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

## 2026-12-13 HANDOFF 정리 때 옮긴 원문 (0.5.10 뒤 API 빈틈 ~ findings N-16)

### 앞서 끝낸 일: API 빈틈 2순위(사용자: "2단계 진행하자")

순서: `csv` → `binary` → `compress`(끝, `d3a80909`) → 신호 처리 → `Future` `await_all` · `await_any` · 타임아웃 →
`net` Unix 소켓(필요) · UDP → HTTP 응답 스트리밍. HTTP 프록시는 3순위로 미룸.

- 끝낸 셋: 결정 `project_csv.md` · `project_binary.md`(이름은 사용자 결정, `bytes` 아님) · `project_compress.md`.
  csv는 Python `csv`와 무작위 3000건 일치. compress는 Zig std가 빠뜨린 gzip CRC · zlib Adler 비교, xz 한도 · 잘림 검사를
  커널이 메운다. zstd · xz 내용 체크섬은 아직 미검사(Zig TODO).
- 언어 고침: `isPlainPlace`의 `.deref`(`xs.* += x`가 매번 전체 복사), `!else` 지역 기본값 `semaOwn`과 숨은 결과 지역의
  `.dead`(`f() !else g()!` segfault).
- 발견: `str.span()`이 쓰기 가능한 `[&]byte`를 줘 리터럴을 바꾼다(findings 6절 N-3). 고치지 않았다.
- 신호 처리 끝(결정 `project_signal.md`): `os.trap` · `Trap.try_wait` · `wait` · `wait(timeout)`(처음 이름 `caught` · `wait_ms`), `os.pid` · `send_signal`. 리뷰 반영.
  Windows는 교차 컴파일만 했다(Windows PC에서 Ctrl-C와 콘솔 `read_line` EOF 여부 확인 필요).
- Future 끝(결정 `project_future_timeout.md`, `97e7ec4a`): `time.await_timeout`, `Future.await_all`. `wait_any`는 이미 있었다.
  리뷰가 찾은 것: 타이머가 든 `wait_any`가 큐의 태스크를 직접 돌려 시간 제한이 무시됨(고침).
- `net` Unix 소켓 · UDP 끝(결정 `project_net_unix_udp.md`): `connect_unix` · `listen_unix`(파일은 남김), `udp_bind` ·
  `send_to` · `recv_from`. macOS · Linux(docker) 시험. Windows 미검증: Cyber 분기는 실행 때 컴파일되어 교차 빌드로 잡히지
  않는다. Windows PC로 `os_signal.cy` · `net_unix_udp.cy` · `await_timeout.cy`를 돌려야 한다(사용자에게 켜 달라고 요청).
- 고침(`6bd58f77`, 결정 `project_net_stop_waits.md`, 사용자: "막히는 호출을 끊을 수 있게"): 소켓에 막힌 spawn 스레드가
  프로그램 끝 · panic을 막던 것. `net`의 대기를 100 ms씩 끊고 루프 체크포인트가 멈춘다. 리뷰 반영으로 Windows 소켓은 모두
  non-blocking(macOS `send`는 blocking 소켓이면 `MSG_DONTWAIT`도 무시), `http`는 VM 스레드가 100 ms씩 보며 끊는다. macOS · Linux(docker) · Windows PC 시험. 곁에 Windows `AF_UNIX` EOF 멈춤도
  사라졌다(HEAD 11/60 → 0/60, 기제 미확인). 남은 것: 이름 찾기 · FFI는 못 끊음, 멈춘 스레드의 소켓 fd는 닫히지 않음(임베딩에서
  다시 돌리면 누수, 결정 문서 끝).
- HTTP 끝(결정 `project_http_download.md`, `375f5ba7`): `http.download(url, path)`. 2xx 본문을 `path` 옆
  `.cyber-<난수>.part`에 흘려 쓰고 rename, 일반 파일이 아닌 `path`는 거절. `io.Reader`로 조각 읽기는 미룸(연결을 여러 호출에
  걸쳐 살리는 설계 필요). 곁고침: `withTimeout`이 시간과 겹쳐 끝난 응답을 버리던 것.
- 고침(`9a95f61d` · `0d6c302f`): FSE 표가 든 zstd 본문이 `error.BadResponse`이던 것. 본문 reader의 버퍼 64 → 2048(zstd가
  표를 2048바이트까지 엿봄). Zig `Client.fetch`도 같은 64라 같은 버그다.
- Windows PC 검증(2026-12-07): 시험 목록 모두 통과, `net` Windows 분기 고침 넷. `AF_UNIX` 멈춤은 위 고침으로 풀림.
- Windows의 `src/test/modules/net.cy`는 8.5초 걸린다(HEAD도 같음, 원인 미조사).
- 기존 버그(findings 6절 N-4): 동시 `http.get` 수천 번에 가끔 'ISCONN' abort. Zig std `posixConnect`의 `EINTR` 처리. `EINTR`
  출처 미확인(재현 `/private/tmp/claude-501/s/097402148106/scratchpad/review2/v4.cy`).
- 기다리는 API 모델(결정 `project_io_blocking_model.md`, `ea4387ef`, 사용자: "api 디자인해서 잘 구분되도록"): 동기 꼴
  함수 하나, 동시성은 부르는 쪽, `try_` · `Duration` 이름 규칙. `Trap.caught` → `try_wait`, `wait_ms` → `wait(timeout)`.
  `Duration`을 core로(사용자 결정, `time.Duration`은 별칭). `format` 본문은 Zig(`durFormat`)라 시작 비용 +0.2 ms.
  2026-12-08 이어서(사용자: "규칙3, 규칙4 진행, cmd.timeout_ms duration 으로 변경 승인"):
  - `e95b2eb4` `Cmd.timeout(d Duration)`. C10K 웹 서버는 할 일 문서만(`project_c10k_server_todo.md`, 사용자: 추후 검토).
  - `2481042c` 규칙 3: fiber 안 `net` 소켓 대기는 fiber만 멈춘다(`fiber_wait.pollFds`, 스레드별 `fd_waits`, POSIX wake
    pipe, `cl_vm_wait` C API). 리뷰 반영(호스트 경로 100 ms, 인라인 작업, poll 실패, close 깨움, ws2_32 링크).
  - `6e03de10` 규칙 4: fiber 안 `http` 요청 · `Cmd.run/read/run_status` · DNS는 `spawn`으로 워커에, stdin(POSIX)은 fd poll,
    `Trap.wait`는 20 ms 확인. `cl_mod_std`로 `os`를 표준 모듈로 표시해 core `@in_fiber` · `@await_fd` 등을 부른다.
    리뷰 반영(취소된 fiber의 `@deinit` 정리, 인라인 작업이 다른 fiber를 막음, `cmd_run` blocking 표시, stdin tryLock).
  - 남긴 것은 결정 문서 "할 일": `Process` 메서드 · 파일은 스레드를 막음, 넘김 경로 시작 +0.6 ms, `Trap.wait` 50 Hz,
    멈출 수 있는 builtin 호출의 빌림 검사, 연결마다 fiber를 더하는 scope.
  - Windows PC 통과(2026-12-08): `net_fiber.cy` · `fiber_offload.cy`(신호 · `sh` 사례는 POSIX만).
  - 빌림 기록 빈틈(사용자: "빌림 검사 빈틈부터 진행합시다"): fiber를 멈추거나 이어 돌리는 내장 호출이 빌림 인자를 기록하지
    않아 다른 fiber가 바꾼 전역을 읽던 use-after-free. `#[runs_script]` 속성과 컴파일러 일치 검사, `Scope` 메서드 `&Scope`화,
    `join` 취소 뒤 `running` 고침. 결정 문서 "빌림 기록" 절. 리뷰 반영(`Fiber.resume` · `cancel`). 남은 것 findings N-5 · N-6.
- 3순위 진행(사용자: "API 빈틈 3순위 진행해", 순서 "작은 것부터": 프록시 → `os.watch` → TOML, 그 뒤 sqlite · http.serve ·
  numpy는 따로 묻는다).
  - HTTP 프록시 끝(결정 `project_http_proxy.md`): 환경 변수(대문자 `HTTP_PROXY` 제외) · `no_proxy` · loopback 제외,
    `Options.proxy`(`''`면 없이), `CONNECT` 터널, `HttpError.ProxyFailed`. Zig `Client.zig`를 `src/std/http_client.zig`로
    복사해 고침(`Cyber:` 주석, Zig 올릴 때 다시 맞춤). 리뷰 반영: 끊긴 요청의 연결이 풀로 돌아가 다음 요청이 그 위에 쓰이던
    기존 버그(이제 요청마다 닫음), 본문 있는 407, `no_proxy` 끝점 · IP 접미사. Windows PC 통과.
  - `os.watch` 끝(결정 `project_os_watch.md`): `Watcher.wait() -> []Change`(묶음, 50 ms debounce, 재귀 기본), Linux
    inotify · macOS FSEvents(dlopen) · Windows `ReadDirectoryChangesW`. `use os` +0.2 ms. 리뷰 반영. Windows PC 통과
    (디렉터리의 `modified`를 버리도록 고침).
  - `toml` 끝(결정 `project_std_toml.md`): TOML 1.1, `json`과 같은 꼴(`parse` · `decode` · `to` · `from` · `encode` ·
    `stringify`), 지역 날짜시각 타입, `diag.unknown`. `toml-test` 1.1 사례 720개 통과(`src/test/assets/toml-test`).
    `use toml` +3 ms(`time` 포함). 리뷰 반영. macOS · Windows PC 시험.
  - 3순위의 작은 셋(프록시 · `os.watch` · TOML) 끝. 다음 sqlite · http.serve · numpy는 사용자에게 묻는다.
- findings 결정(2026-12-08, 사용자: "열린 findings 결정", 모두 권장안). 순서 N-6 → N-5 → N-4 → N-3:
  - N-6: 인자가 `scope` 반환 호출(`G.span()`)이면 receiver 자리를 호출 동안 빌린 것으로 기록.
  - N-5: 템플릿 타입 인스턴스 메서드는 타입 인자에 사용자 타입이 있을 때만 스크립트 호출로 본다.
  - N-4: connect 경로 로컬 패치(`EINTR` 뒤 재호출 대신 poll + `SO_ERROR`, `EISCONN`은 성공).
  - N-3 끝: 읽기 전용 span `[&const]T`(사용자 결정, Zig `[]const T` 식, 내부 `ConstSpan[T]`), `str.span()`이 돌려줌.
    결정 `project_const_span.md`(남은 한계: 복사 불가 원소 인덱싱, 인자 자리만 암묵 변환, `AsSpan` 미구현). Fable 리뷰 반영.
    새 기존 결함 findings N-7 · N-8(span 리터럴의 임시 원소, 필드 span 리터럴 댕글링).
  - N-4 · N-5 · N-6 끝(`07072bb7`, verify 16단계 통과, Fable 리뷰 반영). 남은 꼴은 `project_io_blocking_model.md` 빌림 기록 절.
  - N-7 · N-8 끝(span 리터럴의 임시 원소 · 댕글링, verify 16단계 통과, Fable 리뷰 반영). `_vec`을 먼저 선언하고 `set_local`,
    `Span.init_sequence` 결과의 부모를 임시 `_vec`으로 기록. 리뷰가 찾은 같은 갈래(분기 갈래 값의 임시 빌림 → 새
    `joinBranchBodyOwner`, 원소의 임시 빌림, 안쪽 블록 대입, `?[&]T` 대상, 원소 평가 순서)도 고침. 깨지는 변경은 unreleased 절.
    남김: REPL 마지막 식 `id({1, 2})`는 거부(문장 뒤 값을 보여 주는 구조).

### 앞서 끝낸 일: findings N-1(사용자: "열린 구멍 · 빌림 빈틈", "1안으로 진행해")

결정 `project_alias_exclusivity.md` "지역에 담은 빌림". `^T` 뒤 자리의 빌림을 지역에 담으면(`r := &a.*[0]`, 컨테이너 ·
필드 · `scope` 결과 · 다중 대입) 숨은 `_mark`를 문장 뒤에 두고, 정적 주인을 빌린 지역이 없어지면(비어휘적 수명) 끈다.
Fable 리뷰 두 번 반영. 새 컴파일 오류: 바깥 블록 지역이 안쪽에서 받음, 경로에 인덱스 · 호출, 같은 문장의 뒤쪽 호출 · 대입,
`if` · `while` 머리. 함께 고친 정적 구멍 둘(`?^T` `.?`의 주인, 안쪽 블록 재대입이 옛 주인을 풂). 남김: 표시는 문장 단위.
그 밖의 열린 구멍 후보: `Span` 빌림 순회 `for v[..] |&e|`, 제네릭 함수의 빌림.

### 앞서 끝낸 일: findings N-10(사용자: "N-10", "여러 겹 자동 풀기")

`&^H` · 빌림의 빌림에서 멤버 접근 · 필드 대입 · 메서드 호출이 한 겹 남을 때까지 `.*`를 넣는다(`sema_expr.derefToOneRef`,
전에는 bc_gen null panic). 명시 `hr.*.n`과 같은 IR. 인덱스 · `.?` · `.!`는 한 겹만. Fable 리뷰 반영: 함수 값 필드 호출의
수신자 두 번 평가(기존), `&&` 메서드 힌트의 `.*` 수. verify 16단계 통과. 리뷰가 찾은 기존 결함은 findings N-11 ~ N-15.

### 앞서 끝낸 일: findings N-11 · N-12(사용자: "N-11 · N-12 진행해", "혼합: 호출자 표시 + callee 오류")

호출자: `scope` 호출의 receiver가 `^T`(값 인자 또는 `&p`)면 그 뒤 자리(`p.*`)도 N-1로 표시(`scopeReceiver.target`), 빌림
인자로 넘긴 `scope` 호출 결과(`take(first(&h), h)`)도 표시. callee: `scope` 함수가 매개변수 너머 `^T` 뒤 자리의 빌림을
돌려주면 컴파일 오류(`sema_alias.checkReturnHops` · `deepRef`). 결정 `project_alias_exclusivity.md` "`scope` 함수가 돌려준
빌림", unreleased 절. Fable 리뷰 반영(`^H` 복사를 든 struct · `hr2 := hr` 오탐), 저장소 `.cy` 1472개 새 오류 0, verify 16단계 통과.
남은 구멍은 findings N-16.

### 방금 끝낸 일: findings N-16 남은 꼴(사용자: "N-16 잔여")

결정 `project_alias_exclusivity.md` 끝 절 "`scope` 빌림의 마지막 꼴", unreleased 같은 절, docs.md `scope` parameter 절.

- callee: `deepRef`가 지역 값 경로(`.field` · `.unwrap_nz` · `o.?`)를 따라가 깊은 holder를 본다(`isDeepLocal`). 깊은 자리를
  도는 `for` 캡처는 `Chunk.alias_deep_locals`(`noteDeepCapture`, 복사는 `checkHoldOutlives`가 이음).
- trait 객체: 빌림을 돌려주는 `call_trait`는 `scopeReceiver`가 `unheld` · `trait`로 낸다. 지역 보관 · 실행 코드 호출 인자는
  컴파일 오류, 같은 식 안의 값 읽기는 됨. 수신자가 아닌 `scope` 인자는 `CallTrait.scope_idx`로 그 인자를 표시.
- `!else |e|:` 한 줄 블록 값 인자도 `noteBranchResult`. 갈래 값 인자 문구에 `!else`(기존 시험 셋 문구 갱신).
- Fable 리뷰: 남은 구멍은 모두 이 변경 전부터다. findings N-42(callee 지역 흐름: 갈래 값 · `?else` 기본값 · 빌림의 빌림 ·
  `?&T(x)` 변환 · 다중 대입 · 벡터 원소), N-43(호출 결과 span 원소 `&h.items()[0]`, trait span `for`), N-44(뒤에 선언한 함수의
  같은 이름 지역이 main 지역의 빌림 표시를 늘림, 실행 시간 오탐). 재현은 scratchpad `review/`(세션 끝나면 사라짐).
- 저장소 `.cy` 1615개 컴파일 결과 바뀜은 새 시험뿐. tars-agent `7d84d87`(TODO).
- 다음 후보(사용자 결정): N-42는 꼴을 더하는 대신 빌림 검사기의 loan · owner 전파에 "다른 `^`를 지남" 비트를 얹는 재설계가
  맞아 보인다(결정 문서 끝 절). N-43 · N-44는 따로 작다.

### 앞서 끝낸 일: findings N-41 · N-28 · N-29(사용자: "continue N-41 and N-28, N-29")

- N-41: 컴파일 타임 `Ptr` 역참조(`.deref` 읽기 · 대입, `@index_addr` 결과, `Ptr[RawBuffer]` 인덱스, `&T` · `&&T` 메서드의 `Ptr`
  수신자)를 'Cannot dereference `Ptr[int]` at compile time.'로. `EvalBuffer.@index_addr`(host_const_eval) 결과만 믿는다
  (`cte.ctRefBytes`). 컴파일 타임 본문이 `deny_raw_ptrs`를 건너뛰던 것도 `cte.evalExpr2`가 검사(lib 시험으로 확인한 실제 구멍).
  곁에 `Ptr + 음수` panic.
- N-28: `fnsym` 템플릿 인자의 오버로드 이름을 서명으로 고른다(`cte.evalExpr2` → `sema_expr.overloadForTarget`).
- N-29: 함수 이름의 `&` · `&&`는 'Cannot borrow the function `one`. A function is already a value: `f := one`.'(인자로 넘긴
  `&one`의 `sema_alias.tempSlot` panic도 사라짐, master도 panic이었다).
- 곁에: N-40 · N-31 때 만든 behavior 시험 다섯이 `behavior_test.zig`에 등록되지 않았었다(기대값도 어긋나 있어 고침). 새 시험을
  만들면 등록 여부를 꼭 확인한다(`fd -e cy . src/test`와 `run.case` 대조).
- `c.ast.nodeString` → `c.nodeString`(다른 모듈 노드 panic, Fable 리뷰). Fable 리뷰 반영. tars-agent `52d0abd`(TODO · 오류 표).
- 남김(Low): 템플릿 인자 자리의 N-26 문구 힌트가 `var f fn(int) -> int = twice`꼴(문맥과 조금 다름).

### 앞서 끝낸 일: findings N-31 남은 지수(사용자: "continue")

- 템플릿 후보가 섞인 오버로드 집합도 고른 것을 기억(`rtOverloads`), 키의 함수 자리를 본문 식별자 `bodyId`로(lambda는
  (노드, `Proc.lambda_sig`, form) 사슬, 결과 추론 lambda도 `setLambdaCtx`가 받은 서명), 맞은 단계 `PickPass`도 기억.
  템플릿 꼴 14겹 11.4 → 1.4초(30겹), typed lambda 6겹 9.7 → 1.5초. 결정 `project_overload_exact_match.md` 끝 절.
- Fable 리뷰 두 번 반영: 결과 추론 lambda의 `func.sig` undefined(잘못된 선택 · 모호성 누락), `switch` 안 `#for` case 전개가
  `ct_block_gen`을 올리지 않던 기존 결함.
- 남김: 부모 후보마다 다른 매개변수 타입을 받는 추론 lambda 사슬(7겹 8.6초). 값싼 인자를 lambda보다 먼저 맞추면 줄 수 있다.
- 곁에 N-40 보안 리뷰: 필드로 만든 span 인덱싱 거부(`64094a73`), 새 finding N-41(ct에서 정수 `Ptr` 역참조 segfault, 기존).

### 앞서 끝낸 일: findings N-40(사용자: "continue from the handoff")

- 컴파일 타임의 `&` · `&&` 값과 span 리터럴. `cte.evalBorrowValue`: 대상이 빌림 타입이거나 피연산자가 지역 · 매개변수 · 리터럴 ·
  자리면 빌림 값, 아니면 전처럼 타입 식(`&T`). 임시 값은 `Compiler.ct_temps`(이제 따로 할당한 `*TypeValue`)에 문장 끝까지,
  `var_decl`의 임시 값은 블록 끝까지(`evalStmts`). `initSpanLit`(임시 벡터를 빌림), span 인덱싱은 `ctSpanElemPtr`.
- `ResolveContext.ct_params`가 `*CtParam`을 담는다(슬롯은 `Heap.alloc`으로 따로 할당). 빌림이 가리키는 칸이 map이 자랄 때
  움직이지 않게. boxed 지역 재대입은 박스 제자리(`eval_assign`). 비-boxed 필드 · 원소는 `borrowPlaceType` · `evalBorrowPlace`.
  `EvalStr` 지역은 빌리면 `str`로 바뀐다. 상수 `&&K`는 `checkExBorrowConst`.
- Fable 리뷰 두 번 반영(해시맵 칸 dangling, 비-boxed 필드 `&&`가 복사본을 고침, span 지역이 문장 끝에 해제, 재대입 뒤 해제된
  박스, `&n`의 재빌림 오해석, `EvalStr` 타입 교체).
- behavior `meta/ct_borrow_arg` · `ct_ex_borrow_const_arg_error` · `ct_span_index_error`, docs.md Inline evaluation, unreleased 절.
- 남김: span 원소 대입('Unsupported Span'), ct `for xs |x|`('Unsupported for_iter_stmt.'), 필드 대입('Unsupported accessExpr.'),
  ct `a[..]` 범위('Unsupported compile-time expression: `range`').

### 앞서 끝낸 일: findings N-39(사용자: "배타성 오류")

- 바깥 호출의 수신자 · 앞 인자 · `==` 왼쪽 · 리터럴 빌림 필드가 쥔 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류
  (`sema_borrow.checkOuterHeld`, `sema_ex_borrow2`와 `ArgBorrows.add`에서). `v.add(reset(&&v))`, `self.v.add(self.zap())`.
- 허용: 읽기만 하는 안쪽 호출, 다른 필드, `&&self` 수신자(`xs.append(xs.pop().?)`), 인덱스 대입 수신자(`Chunk.set_index_rec`),
  원소 수신자. Fable 리뷰 반영(처음 판은 `self`를 못 잡고 스택 관용구 · 인덱스 대입을 거부했다).
- 저장소 · tars-agent · cyber.nvim `.cy` 1594개 새 오류 0(스윕 스크립트 `scratchpad/n39/sweep.sh`, 세션 임시).
- 남김(`project_eval_order.md` 끝 절): 필드는 첫 단계만, 클로저 인자 본문도 잡음, 고정 배열 원소 수신자, 전역 · `^T` 별칭.
- tars-agent `prompt/cyber-subset.en.md`에 오류 안내 한 줄.

### 앞서 끝낸 일: findings N-36(사용자: "continue from the handoff")

- 컴파일 타임 임시 수신자의 `scope` 메서드가 돌려준 빌림이 해제된 값을 가리키던 것. `Compiler.ct_temps`에 두고 문장 끝
  (`cte.evalStmts`) · 컴파일 끝에 해제. 메서드 호출 · `scope` 연산자 메서드 · `scope` `@index`. behavior `meta/ct_scope_temp_recv`.
- 새 finding N-40: ct에서 `id(&P{...})`가 'Expected type `Any`', `first({4, 5})`가 'Unsupported compile-time expression: `init_lit`'.

### 앞서 끝낸 일: findings N-38(사용자: "continue from the handoff")

- 왼쪽 피연산자의 자리 읽기(지역 · 필드 · `p.*` · `self.x`)가 오른쪽 호출 뒤에 읽히던 것(`n + inc(&n)` 8, `k.x + k.bump()` 8,
  `[]int{n, inc(&n)}` `{8, 0}`). 뒤 피연산자에 그 자리를 바꿀 수 있는 호출이 있을 때만 `_seq`로 먼저 읽는다(`sema_move.seqSettle` ·
  `seqMayChange`, `ir.Buffer.borrow_roots`). 이항식 왼쪽, 리터럴 원소, 범위 · `for` 범위 시작, `with Ops` newtype.
- Fable 리뷰 반영: 파괴 IR의 주소는 기록하지 않음(`semaDestructLocal`), settle이 앞 항목도 함께 담음, `NoCopy`는 담지 않음.
- behavior `functions/eval_order_place`, docs.md Operators 절, `project_eval_order.md` "자리 읽기", unreleased 절.
- 남김: 복합 대입 좌변 지역 키(`xs[i] += inc(&i)`), 다른 별칭(`a.x + inc(&b.x)`로 같은 메모리), 복사본의 fiber 취소 누수.
  새 finding N-39(끝).

### 앞서 끝낸 일: findings N-37(사용자: "continue")

- `&&self` 메서드의 컴파일 타임 panic. 원인은 `sema_func.matchPreArgCt` 수신자 갈래가 불일치 뒤 함수 끝으로 흘러 `true`와 정의되지
  않은 값을 돌려준 것. 바로 돌아가게 하고 `&&T` 매개변수는 box 포인터, `&&T → &T` · `&T → T` 강등을 더했다. `heap_value`의
  복사 · 해제 · `copyValueTo`가 borrow를 비소유 포인터로 다룬다.
- Fable 리뷰 두 번 반영: 필드 · 원소 수신자는 그 자리를 빌린다(`cte.evalRecvPlace`, `placeType`로 인덱스 평가 없이 먼저 판정),
  `const` 초기식에서 상수(모듈 한정 포함)에 `&&` 메서드는 런타임 문구로 오류(`checkExBorrowConstRecv`).
- behavior `meta/ct_ex_borrow_method` · `ct_ex_borrow_const_error`, docs.md Inline evaluation, unreleased 절.
- 새 finding N-38(런타임 `k.x + k.bump()`가 왼쪽 필드를 호출 뒤에 읽음, 런타임 8 · ct 7). 남김(N-37 줄): 필드 대입, enum `&` 수신자,
  최상위 `const` ct 오버로드의 모호성 검사 없음.

### 앞서 끝낸 일: findings N-35(사용자: "continue")

- 컴파일 타임 값의 `?str`(`const Z ?str = 'z'`, `?str` 필드 · choice payload · ct 함수 반환): `cte.evalFitTarget`의 옵션 갈래가 자식으로
  재귀 fit. `evalExpr2` 타입 오류 경로의 `res_val` 누수, `.ct_var` 결과 복사본 누수도 고침.
- Fable 리뷰가 찾은 오버로드 회귀를 막느라 컴파일 타임 호출에 정확 단계를 넣었다(`matchFuncSymAll`, `Chunk.ct_exact_pass` ·
  `ct_exact_arg`, `evalCtCallArg`): 인자 자신을 옵션으로 감싸지 않고 문자열 리터럴은 rune이 아니다. 후보는 순서대로 resolve,
  맞지 않은 후보의 step은 되돌림, 고른 후보의 본문 평가 전에 표시를 끈다. 일반 단계에도 rune 라운드. 런타임 정확 단계는 옵션 아닌
  `const`를 `?T`에 정확 일치로 치지 않는다(`const T str`의 `f(T)` 모호 오류도 풀림). 템플릿이 먼저인 `const A = f(3)`이 `int` 판으로.
- behavior `types/const_option_str`, `meta/ct_assign_type_error` · `ct_overload_option`, docs.md Constants · 오버로드 절, unreleased 절.
- 남김: `??str` · `?str` 둘 다 감쌀 때 선언 순서, `const A ?float = 3`, ct의 `if a |s|`('Unsupported if_unwrap_stmt.').
- verify 04(notrace)에서 `modules/retry.cy`의 fiber 순서 검사(`a0 b0 b1 b2 a1 a2`, 30 ms · 10 ms 간격)가 부하로 한 번 실패했다.
  단독 세 번은 통과. 간격을 넓히거나 순서 대신 집합을 검사할지 볼 만하다.

### 앞서 끝낸 일: findings N-33(사용자: "continue from the handoff")

- 컴파일 타임 지역 · 매개변수의 메서드 호출('Unsupported ct_var'). `cte.evalCallExpr`가 `.ct_var` 수신자를 빌려 넘긴다(인자는 callee로
  복사, `&self`는 지역을 바꾼다). 매개변수는 `setCtParam` 그대로 두고 `funcParamSlot`으로 대입 때 변수로 올리고 수신자일 때 슬롯을
  빌린다(모두 변수로 바꾸면 `type` · `fnsym` 매개변수가 'TODO ct_var' 경로 여럿에 걸려 `meta.has_decl(T, ...)`가 깨졌다).
- `strRecvForCt`: `str` · `&str` 수신자는 `EvalStr`의 `len` · `@index`로(`s.len()`, `s[1]`, `'abc'.last()`), 컴파일 타임 본문 없는
  함수는 'Inline eval: `str.upper` can not run at compile time.'.
- Fable 리뷰 두 번 반영: 대입 우변이 캡처를 선언해 `ct_params`가 재해시되면 쓰던 슬롯이 해제되던 것(지역에도 있던 결함)도 고침.
- behavior `meta/ct_local_method` · `ct_str_method_error`, docs.md Inline evaluation 절, unreleased 절.
- 새 finding N-36(임시 수신자 메서드가 돌려준 빌림이 해제된 값, ct 0 · 런타임 5), N-37(`&&self` 컴파일 타임 panic).
  남김(N-33 줄): 대입 타입 오류의 우변 누수(N-35 경로), `str` 매개변수 `==`, 필드 대입 'Unsupported accessExpr.'.

### 앞서 끝낸 일: findings N-34(사용자: "continue from the handoff")

- choice 값의 `const`가 컴파일러 panic이던 것. cte가 choice case 호출을 직접 만든다(`cte.callSymCt` → `heap.newChoice`, 전에는
  `callSym`이 런타임 IR을 돌려줌), `heap_value.copyValueTo` · `ct_inline.value`에 choice 갈래, `isConstExpandable` · `isConstEligible`이
  choice · option을 받는다(`const N ?int = 3`도 이제 된다). `cunion` 상수는 'A `cunion` value can not be made at compile time.',
  변수 너머 호출(`const X = gf(1)`)은 panic 대신 'Expected compile-time value.'.
- behavior `types/choice_const` · `cunion_const_error`, `meta/ct_call_global_func_error`, docs.md Constants 절, unreleased 절. Fable 리뷰 반영.
- 남김(findings N-34 줄): ct 비교 `A == Shape.mid(7)`, 점 추론 `.mid(8)`, 타입보다 앞선 상수의 선언 순서. 새 finding N-35(ct에서
  `EvalStr` → `?str` 변환 없음 · 오류 경로 1바이트 누수).

### 앞서 끝낸 일: findings O-21(사용자: "continue from the handoff")

- 값의 패딩 바이트를 0으로. `gen_init_to`가 필드가 덮지 않는 바이트를 첫 빈칸부터 마지막 빈칸까지 `memsetz` 한 번으로 채운다
  (`push_zero_gaps`), 배열은 원소 뒤 꼬리. `gen_init_regs` 빠른 경로는 필드가 타입을 꽉 채울 때만(리뷰가 찾은 구멍:
  `Shape.mid(7)` · `U.i(7)` · `!T` error 쪽). `cunion` case 대입은 전처럼 나머지를 둔다. Debug 좁은 struct 루프 약 4% 느림.
- behavior `types/struct_padding_zeroed`, unreleased 절, docs.md 메모리 배치 · `cunion` 절.
- 새 finding N-34: choice 값의 `const`가 컴파일러 panic(위에서 끝냄).

### 앞서 끝낸 일: findings N-30(사용자: "continue from the handoff")

- 컴파일 타임 평가의 메모리 상한. 컴파일러 힙의 allocator를 `Compiler.eval_account`(`MemAccount`)로 감싸 `Heap.reserve`의
  `reserveEval`이 컴파일 하나에 늘어난 살아 있는 바이트 256 MiB · 할당 누계 4 GiB에서 거절, `cte.evalExpr`(가장 안쪽 식)이나
  `zErrConstEvalFunc2`가 'Compile-time evaluation uses too much memory. ...' · '... allocates too much memory. ...' 컴파일 오류로
  바꾼다(`reportEvalMemory`). 남은 거절은 `Compiler.compile` catch가 보고. 커밋 `4e0058bb`, 전체 verify 16단계 rc=0.
- Fable 리뷰 반영: 힙이 풀기만 하는 것(템플릿 인스턴스 · `ct_params`)은 `Heap.table_alloc`, `reserveEval`은 부호 있는 차이,
  끊긴 평가는 `eval_abandoned`로 sweep, 문구 둘로 나눔. verify가 찾은 wasm32: 64비트 atomic 없음 · 포화 덧셈은 `u64` 비교로.
- 결정 `project_compiler_limits.md`, behavior `meta/ct_eval_{memory,alloc,memory_convert}_error`, lib-test 리셋 뒤 한도.
- 새 finding N-33: cte 지역 `str`의 메서드 호출(`t.len()`)이 'Unsupported ct_var'(기존 결함).

### 앞서 끝낸 일: findings N-32(사용자: "continue")

- 한 글자 리터럴에서 `int` · `str` 오버로드가 선언 순서로 갈리던 것. 정확 단계에서 문자열 리터럴(여러 줄 포함)은 정수 · raw
  매개변수에 정확 일치가 아니고(`literal_fits_exact`), 변환 단계에서 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함,
  `takesRuneLiteral`)를 뒤로 미룬다(`rune_rounds`, `plainRtOverloads` 집합만: 템플릿이 있으면 `byte('/')`가 `@init(x %T)`로 갔다).
  모호성 프로브도 같은 순서 · `interchangeableSigs`가 `int` 대 `?str` 면제. 실패 보고 후보는 `betterMismatch`로 전과 같게.
- 바뀐 값: `bool('1')`이 `false`, `regex.Captures['y']` panic 고침. `?str` · `!str` 둘 다면 모호성 오류. tars-agent `prompt/cyber-subset.en.md`
  · agent-guide에 한 줄(tars-agent 커밋, push 안 함).
- 남김: 괄호 리터럴, 컴파일 타임 호출, 템플릿 · ct 전용 후보가 섞인 집합.

### 앞서 끝낸 일: findings N-31(사용자: "continue")

- 겹친 오버로드 호출의 분석이 깊이에 지수(후보 셋 14겹 Debug 12초)이던 것. 안쪽 호출이 고른 오버로드를 가장 바깥 매칭 동안
  `Chunk.overload_picked`에 적고(키: 노드 · FuncSym · 본문 함수 · ct 세대 · resolve 문맥 `resolveCtxId`), 다시 분석할 때 그 하나만
  같은 단계로 맞춘다(`matchPickedOverload`, 실패하면 전체). 대상은 `plainRtOverloads`(템플릿 · ct 전용 없음)와 `!req_value`.
  14겹 0.6초. 결정 `project_overload_exact_match.md` 끝 절.
- 시험에서 찾은 함정: 템플릿 타입 필드 기본값은 인스턴스마다 같은 노드라, resolve 문맥 없이 기억하면 `Box[int]`가 `foo(float)`을
  변환으로 골랐다. `ambiguity_checked` 키에도 문맥을 더해, 한 호출의 인자로 쓴 다른 인스턴스의 기본값도 모호성 검사된다(깨지는 변경).
- 남김: 템플릿 후보가 섞인 집합(14겹 8초), 오버로드 호출의 lambda 인자 안 중첩(6겹 15.7초).
- 새 finding N-32: 한 글자 리터럴에서 `int` · `str` 오버로드가 선언 순서로 갈림(매뉴얼은 '먼저 문자열').

### 앞서 끝낸 일: O-20 보안 리뷰 반영 · findings O-22(사용자: "continue from the handoff")

- `77cf64e0`(O-20 후속, 자동 보안 리뷰): 오버로드 프로브가 버린 ct 단계를 되돌리기만 해서 겹친 오버로드 인자가
  (후보 수)^(깊이) × 1000000단계를 쓰던 것. 되돌리지 않는 `Compiler.ct_eval_work`를 4000000에서 끊고(`MaxInlineEvalWork`),
  `checkAmbiguousCallArgs`의 두 catch가 `ct_limit_reached`면 오류를 삼키지 않는다. behavior `meta/ct_eval_work_error`(Debug 약 8초).
  Fable 리뷰가 찾은 새 finding N-31: ct 평가 없이도 겹친 오버로드 호출의 sema가 깊이에 지수(후보 셋 14겹 Debug 12초).
- `360a947d`(O-22): 시프트 횟수가 폭 이상이면 `<<` · `>>`는 0(Go와 같음, `asr`은 이미 부호), 음수 횟수는 큰 횟수. `LSL` · `LSR`
  핸들러가 `right > 63`, `.lsl`도 `gen_width_binop`(좁은 횟수 zero-extend), cte · `fold_const_int`도 같다. 깨지는 변경
  (`1 << 64`가 1 → 0). behavior `core/int_shift_count`, `number_const_ops` 기대값 변경. study 05장 · README 메모 갱신.

### 앞서 끝낸 일: findings O-20(사용자: "continue from the handoff")

cte에 평가 예산이 없어 큰 범위 `for` · 넓은 재귀가 컴파일러를 끝없이 붙잡던 것. 컴파일 하나에 반복 · 호출 1000000단계
(`sema_resolve.countInlineEvalStep`, `Compiler.ct_eval_steps`), 템플릿 인스턴스 50000개(`countTemplateInstance`, Fable 리뷰가 찾은
재귀 템플릿 지수 우회). 계측한 정상 최대는 2181단계 · 2298개. 곁에: cte `for` 안 `return`이 루프를 끝냄, 오버로드 매칭 · 모호성
프로브가 버린 분석의 단계 복원, 한도에 닿으면 오류 복구 멈춤(`ct_limit_reached`), `cl_find_type` · `cl_expand_type_template`에서
셈 초기화. docs.md 예 `fib(30)` → `fib(25)`(깨지는 변경). behavior `meta/ct_eval_steps_error` · `ct_eval_steps_overload` ·
`ct_eval_loop`. 결정 `project_compiler_limits.md`. 리뷰가 찾은 새 finding N-30(cte 값 크기 무제한 → 7 GB 뒤 `@intCast` abort).
남김: 호스트 interrupt를 컴파일 중에 보지 않음, 올리는 수단(`@setEvalBranchQuota` 식) 없음.

### 앞서 끝낸 일: findings O-18 · O-19(사용자: "continue from the handoff")

- O-18(`ac761782`): 블록 둘째 줄부터 탭 · 공백이 바뀌면 문구가 반대이던 것. `consumeNextLineIndent`가 `req_indent`를 본다. 리뷰 반영:
  최상위 탭 줄은 'Unexpected indentation.'. behavior `syntax/next_line_*_error` · `root_tab_indent_error`.
- O-19(`f78d0834`): 결과 타입 추론 lambda 중첩이 깊이에 지수(ReleaseSafe 20겹 3초 → 0.01초, 40겹 0.01초). `Proc.lambda_ctx`(부모
  문맥 · 노드 · 서명 · form intern, `sema_local.setLambdaCtx`)로 `Chunk.infer_ret_memo`. 문맥 공유 조건 `LambdaAt`(resolve 스택 길이 ·
  ct 지역 수가 부모 lambda 때와 같음). Fable 리뷰 두 번 반영(템플릿 필드 기본값, `#if` 뒤 lambda, `#for` 캡처 안 lambda). 곁에 `#for`
  반복마다 `ct_block_gen`을 올림(O-23 메모가 반복을 구별 못 하던 기존 결함). 결정 `project_compiler_limits.md`, lib-test, behavior
  `functions/lambda_infer_nested`. 남김: `#for` 안에 겹겹이 든 추론 lambda는 여전히 반복마다 새 문맥(정확하지만 메모 없음).

### 앞서 끝낸 일: findings O-23(사용자: "continue from the handoff")

호출식 인자(`h(get())`)의 오버로드 모호성 검사가 건너뛰어져 선언 순서가 결과를 정하던 것. 호출식 인자를 대상 없이 한 번 분석해
`Argument.probe_resolved`로 후보마다 변환만 맞춰 본다(`sema_func.checkAmbiguousCallArgs`). 중첩 호출의 지수 증가를 막는 메모
`Chunk.ambiguity_checked`(노드 · 함수 · ct 블록 세대, 바깥 매칭이 끝나면 비움). 힌트의 결과 타입은 `as[!int] x`. Fable 리뷰가 찾은
`#for` 메모 회귀와 `borrow_pending` 거짓 빌림 오류를 고침. 결정 `project_overload_exact_match.md` 끝 절, behavior 셋, 전체 1417 통과.
남김: 람다 · 블록 · 그 밖의 식(`a + b`) 인자는 여전히 미검사.

### 앞서 끝낸 일: findings N-26(사용자: "go on")

오버로드된 함수 이름 값이 문구 없는 'AmbiguousSymbol'(`sema_expr.symbol2`가 문구 자리에 이름을 넣음)이던 것. 대상이 함수 타입
(`fn` · `Func` · `&OpaqueFunc`와 옵션)이면 서명이 맞는 오버로드 하나를 고르고(`overloadForTarget`, `xs.sort(less)`), 아니면 쓴 경로
(`S.m`, `sema_expr.symbolOfAccess`)와 대안을 적은 오류. behavior `functions/overload_func_value` · `_error`, docs.md 오버로딩 절. Fable
리뷰 반영. 기존으로 남김(사용자: 등록만 하고 나중에 점검): findings N-28(`Foo[twice]` 템플릿 인자의 오버로드), N-29(`&twice` · `&one` 문구).
캐시 정리로 `.zig-cache`를 통째로 지웠다(83G).

### 앞서 끝낸 일: findings N-27(사용자: "nice go next n 27")

`fnsym(...)`이 별칭 밖에서 파스 오류이던 것. 파서가 타입 자리 · 식 어디서나 `parseFuncSymType`. 곁에 매개변수 · 반환 · 람다의
`fnsym`(별칭 포함, 0.5.10부터) 'TODO: .func_sym size' panic을 `sema_type.checkSigType` 오류로, 벡터 원소 · 결과 · case payload의
크기 없는 타입을 `requireSize`로. docs.md `fnsym` 예를 돌아가게 고침. behavior 셋 추가, 전체 1412 통과. Fable 리뷰 반영. 남김(findings
N-27 줄): `fn(Fn1) -> int` 통과, `!Fn1` 오류 위치 core, 함수 템플릿의 `fnsym(T)`. 

### 앞서 끝낸 일: findings N-25(사용자: "continue")

`fn g(x foo)`(해석된 함수 이름을 타입 자리에)가 'TODO: .func_sym size' panic이던 것. 괄호와 무관했다. `cte.deriveCtExprType2`가 함수
심볼을 크기 없는 `funcsym` 타입으로 바꾸던 갈래를 지워 언제나 'Can not derive type from `foo`. Found `func`.', `builtinTypeOverFunc`는
괄호를 지난다. 깨지는 변경: `type W[const F foo]`(문서에 없던 용법)도 오류, 대안 `fnsym` 별칭(docs.md · unreleased). behavior
`functions/func_as_param_type_error` · `func_as_const_param_type_error`. Fable 리뷰 반영(api.json 차이 없음). 새 항목 N-27(docs.md
`const HASH fnsym(K)->int` 예가 파스 오류).

### 앞서 끝낸 일: findings N-23(사용자: "continue from the handoff")

`fn float()`가 있는 모듈에서 `^float` · `!float` · `error!float`이 함수를 집어 컴파일 오류이던 것. `cte.evalTypeOperand`(추론 평가 +
`builtinTypeOverFunc`)를 `.ref` · `.error_union` 자식 · `.lnot`에 썼다. behavior `functions/func_named_like_type`에 사례, docs.md 예,
unreleased 절, `project_std_random.md` 한 줄. Fable 리뷰: 결함 없음. 리뷰가 찾은 새 항목 N-25(`fn g(x (float))` 컴파일러 panic
'TODO: .func_sym size', 괄호 타입은 보정 없음), N-26(오버로드한 `float`의 값 자리 `!float`이 문구 없는 `AmbiguousSymbol`).

### 앞서 끝낸 일: findings N-24(사용자: "N-24 진행해")

64 KiB 넘는 값 타입 · 512 KiB 넘는 프레임이 bc_gen의 u16 캐스트에서 호스트 panic하던 것. 값 타입 65535바이트
(`sema_type.checkValueSize`, 레이아웃 여덟 곳, `[N]T` 곱 넘침 검사), 프레임 65535슬롯(`bc_gen.reserve_reg_at`, 임시는 `c.curNode`,
인라인 중이면 함수 위치) 컴파일 오류. Fable 리뷰가 찾은 조용한 오답도 고침: `genAddressOfField`의 `add_i16`이 32768 이상 오프셋을
부호 확장(`&p.c`가 엉뚱한 주소) → `const_64` + `add`. `resolveStructFields` 실패 시 `resolving_struct` errdefer, bc_gen의
`pushChunkResolveContext` caller를 null로(오류마다 붙던 파일 첫 줄 trace 제거). behavior 4개(`types/struct_too_large_error` ·
`vector_too_large_error` · `value_size_limit`, `functions/frame_too_large_error`), docs.md 한계 절, agent-guide 한 줄, unreleased 절,
결정 표 두 줄. 남김: 감싸는 타입(`?T`, `FutureValue[T]`)이 한계 가까운 `T`에서 core 안 위치로 오류(문서에만 적음).

### 앞서 끝낸 일: findings N-22(사용자: "continue from the handoff")

`^^^...T` 컴파일 시간이 겹마다 두 배이던 것. cte `.ref`가 자식을 `eval`한 뒤 `expand_template_ast`로 다시 평가했다. 평가한 값으로
`expand_template2`(placeholder면 `infer_t`). lib-test `Nested pointer types compile in linear time.`, unreleased 절,
`project_compiler_limits.md` 검증 줄. `[]`는 겹마다 Slice 인스턴스 약 35 ms(Debug)로 선형이라 둠. Fable 리뷰: 동등, 결함 없음.
리뷰가 찾은 새 항목 N-23(`^float`만 `builtinTypeOverFunc` 보정 없음), N-24(`[2]` 16겹 값이 `reserve_reg` panic, 값 크기 한계 없음).

### 앞서 끝낸 일: findings N-21(사용자: "continue from the handoff")

깊은 중첩 · 긴 체인이 컴파일러 네이티브 스택을 넘겨 segfault하던 것. sema 중첩 256단(`sema.enterNest`, `Compiler.sema_nest`) · 파서
1000단(`Parser.enterNest`, 왼쪽 체인 · 함수 타입 반환 · `use` 경로 포함) 컴파일 오류, `Lifetime`을 `packed struct(u16)`(블록 깊이
u14, `if` 문 130겹 abort 고침), CLI · LSP · 테스트 실행 파일 메인 스택 64 MiB(`build.zig` `setMainStack`, wasm 제외).
`project_compiler_limits.md` 표 · 검증, unreleased 절. Fable 리뷰 반영. 남김: cte · 타입 자리는 파서 한계만, wasm 스택에서 256단
미검증, worker(16 MiB) Debug의 `cy.eval`. 리뷰가 찾은 새 결함 N-22(포인터 타입 중첩 컴파일 시간 지수). tars-agent TODO에 임베딩
스택 요구를 적음(커밋, push 안 함).

### 앞서 끝낸 일: findings O-17(사용자: "continue")

16777215바이트를 넘는 소스는 `Tokenizer.tokenize` 시작에서 오류(`MaxSrcLen`, 토큰 시작 위치 24비트). 한계 표
`project_compiler_limits.md`에 줄을 더했다. 뒤이어 240바이트를 넘는 소스 줄은 오류 표시에서 잘라 보인다(`debug.shownLine`). 리뷰 중 새 발견 N-21(위에서 끝냄).

### 앞서 끝낸 일: findings O-15(사용자: "continue")

함수 값 · 함수 union · trait 호출 뒤에도 반환이 닫힌 error set이면 `chk_err_set`(mode 비트 2, 피연산자는 반환 타입)을 붙인다
(`bc_gen.push_chk_err_set_dyn`, `project_error_sets.md` 끝 절).

### 앞서 끝낸 일: findings O-14(사용자: "continue")

`meta.load`는 메인 소스 폴더 아래만 읽는다(절대 경로 · 위로 나가는 `..` · 밖을 가리키는 링크는 컴파일 오류), `deny_ffi`가 호출을
막는다(`project_meta_load_root.md`).

### 앞서 끝낸 일: findings N-2 · F-273(사용자: "continue")

힙 값을 담은 전역(`isManaged`)은 main 스레드의 것: 주소를 `global_addr` opcode로 얻고, 스레드 id가 0이 아니면 panic 'A
spawned thread cannot use the global ...'(`project_spawn_globals.md`). 실행 시간 검사라 호출 그래프 분석이 없다. 숫자 전역은
전처럼 공유. 버린 안: 컴파일 오류(함수 값 너머를 모름), thread-local, 잠금. 남은 것: 동기화 타입(Mutex 등) 없음.

### 앞서 끝낸 일: findings N-9(사용자: "continue")

span 출력: `to_print_string`의 Slice 갈래가 `Span` · `ConstSpan`도 받아 core 끝의 `to_seq_string`으로 원소를 찍는다(복사할
수 없는 원소는 빌려 읽음). `str(s)`는 `str([]T)`처럼 오류로 둠. Fable 리뷰 반영(NoCopy 원소 회귀). core 줄 번호를 기대하는
테스트가 31개라 core 앞부분의 줄 수를 바꾸지 않았다. 뒤이어 두 겹 임베딩(`get_embedded_sym`이 깊이 찾고 `semaEmbeddedRec`가
수신자를 내려감, Go처럼 가장 얕은 깊이를 고르고 같은 깊이 둘은 모호성 오류)과 `dump_str`의 span(`dump_elem_str`)도
고쳤다(`8957b61d`). 이어서 임베딩 멤버의 힌트 · LSP 완성(`Type.embeddedTypes`를 `suggestMember` · `suggestField` ·
`refs.members`가 씀, `482e1a4d`). 이어서 템플릿 인스턴스의 완성 메서드(`Items.addTypeMembers`, `variant_func`의 detail · kind)와 필드 대입 오타 힌트.
남은 LSP 한계: `#[cond]` 거짓 메서드 · 값 뒤 타입 함수가 목록에 나옴, `Box[int].`은 빈 목록(식이 refs에 없음).

### 앞서 끝낸 일: findings N-14 · N-15(사용자: "continue")

`cunion` case를 참조 너머에서 읽고(`semaAccessFieldName`이 참조를 한 번 풂), case 대입은 값 · 참조 모두 offset 0
`set_field`(C처럼 앞자리만 씀). 임베딩 멤버의 메서드는 참조 너머에서도 찾고(`semaCallExpr`), 임베딩 필드 대입은 멤버로
`semaField` 후 `semaAssignToAccessStmt`를 되풀이. 남긴 것: 두 겹 임베딩의 안쪽 멤버(`h.a`, 전부터 읽기도 안 됨).
Fable 리뷰 반영: 빌림 payload case는 선언 오류(깨지는 변경), 구조체 case 필드 대입 panic 고침, 임베딩 오류 문구 고침.
테스트 `types/cunion_ref` · `cunion_case_assign_type_error` · `cunion_borrow_case_error` · `type_embedding_ref`.

### 앞서 끝낸 일: findings N-20(사용자: "continue from you suggestion")

결정 `project_alias_exclusivity.md` 끝 절 "리터럴 너머 빌림의 남은 꼴과 `scope` 호출 중 참조 교체". `tempSlot` ·
`lentTempSlot` · `tempRoot`가 리터럴의 인덱스(상수가 아니면 전체) · 옵션 풀기(변환 포함) · 수신자 · 빌림 필드 너머 `&p` ·
`scope` 값 사슬을 따라 표시, 갈래 값 필드 · 수신자는 컴파일 오류. `scope` 매개변수 인자는 가는 길의 참조를 모두 호출 동안
표시(`markArg`, 함수 값 호출 포함). 보수적: 결과를 담지 않아도, 참조를 든 객체의 배타 빌림도 panic(문서화). Fable 리뷰
반영.

### 앞서 끝낸 일: findings N-19(사용자: HANDOFF "continue")

결정 `project_alias_exclusivity.md` 끝 절 "임시 값 필드 인자와 호출 결과 `^` 변환". 리터럴 필드 인자(`usem(W{p=&m.*}.p)`)를
`tempFieldSlot`으로 표시, `^`→`&` 변환의 호출 결과를 문장 동안 숨은 지역에 담아 누수 고침(지역에 담으면 'shorter
lifetime' 오류), `clearWrapped`로 `pick(W{...})` 오탐 고침. `seq3`은 N-16 규칙대로라 오탐 아님. Fable 리뷰 반영(숨은 지역 안
builtin `scope` 호출 컴파일러 panic, 빌림 필드 너머 읽기 `W{p=&m.*}.p.xs`가 원본을 놓던 기존 버그). 남은 기존 구멍은 findings
N-20(끝).

### 앞서 끝낸 일: findings N-18(사용자: "건전성 구멍 N-18")

결정 `project_alias_exclusivity.md` 끝 절 "값 인자에 감싼 빌림". `sema_alias.wrappedPlaces`가 값 인자 안 `&p` · `^` 변환 ·
`scope` 호출 자리를 호출 동안 표시. 값 안 앞선 호출 뒤 `^` 읽기 · 갈래 식 값 인자는 컴파일 오류. Fable 리뷰 반영. 남은
것은 N-19로 끝냈다.

### 앞서 끝낸 일: findings N-13 · N-17(사용자: "N-13 진행해", 뒤 인자 엄격함 "추천대로 승인")

결정 `project_alias_exclusivity.md` 끝 절. `&n.next.?`(`?^N`)를 코드 생성하고(`genAddressOf2` `unwrap_nz`), 실행 시간
표시가 `.?`를 지나 옵션 자리 · 전역까지 보게, `?fn` 같은 소유 안 하는 zero union 옵션 대입도 검사. 곁에 기존 구멍
N-17(`^M`→`&M` 암묵 변환 `bitcast`를 표시가 몰랐음) 고침. Fable 리뷰 반영. 남은 기존 구멍 findings N-18(빌림을 감싼 값
인자의 호출 동안 표시).

### 앞서 끝낸 일: findings N-16 뒤쪽 호출 · 바깥 `?&T` 지역(사용자: HANDOFF "continue")

결정 `project_alias_exclusivity.md` 끝 절 "같은 문장 뒤쪽 호출 · 바깥 `?&T` 지역". `scope` 호출을 `CreatedBorrow{call_only}`로
적어 `r, k := first_of(&h), grow(h2)`를 거절, 호출 인자 안의 빌림(`scope` 호출 · 갈래 값 · 구조체 안 `&p`)을 뒤 인자가
바꿀 수 있으면 오류(`laterIn`), `?&T` · 구조체 · 갈래 값으로 바깥 지역에 담기면 오류(`sourceLocals`, `alias_branch_srcs`).
곁에 갈래 사이 `later` 오탐(기존) 고침(`saveSiblingLater`). Fable 리뷰 두 번 반영(회귀 둘: `branch_result` AND,
`?else` 옵션 식이 지역에 담은 빌림). 깨지는 변경: 뒤 인자가 스크립트 호출이면 자리를 안 바꿔도 오류(`cmp(first(&h),
first(&h2))`, 사용자에게 알림). 저장소 `.cy` 1491개 컴파일 결과 바뀜은 새 테스트뿐. 남은 것: `!else |e|:` 블록 결과 인자,
`ident(if ...)` 오탐(기존), 조건 안 갈래 값 과포함 오탐.

### 앞서 끝낸 일: findings N-16 호출자 쪽(사용자: "N-16 호출자 쪽")

`^` 빌림 인자(`first(p)`, `hr &^H`) · builtin 원소(`&hs[0]`, 지역 · 상수 인덱스) · `if` 식 · `?else` 갈래의 `scope` 호출
(`noteBranchValue`) · `if`/`while` 캡처(`holdCapture`, 본문 끝까지)를 표시. 호출이 돌려준 `^`(`first(href(&w))`)는 컴파일
오류. 결정 `project_alias_exclusivity.md` 끝 절, unreleased 절. Fable 리뷰 반영(바깥 문장 머리의 `alias_created`를 보던 것 →
`Chunk.alias_stmt_created`, 사용자 함수 두 번 평가 → `builtinIndex`). 저장소 `.cy` 컴파일 결과 바뀜 0, verify 16단계 통과.
남은 것(findings N-16 행): trait 객체 수신자, callee 지역 필드 · 옵션 · `for` 바인딩(i2 · i15 · i11 · i17), 같은 문장 뒤쪽
호출(`r, k := first(&h), grow(h2)`, 기존), 바깥 `?&T` 지역에 담음(`out = r`, 기존), 상수 아닌 인덱스는 오류.
재현은 scratchpad `review2/` · `review3/`(세션 끝나면 사라짐).

### 앞서 끝낸 일: JS · Node · numpy 대비 API 빈틈 1순위

결정 `docs/decisions/project_std_gap_js_numpy.md`. map · filter는 넣지 않는다(사용자 결정, `for`). 1순위 모두 구현.

- core: `split_once` · `split_once_last`(`?StrSplit`) · `strip_prefix` · `strip_suffix`, `Set` 집합 연산 7개(`a.union(&b)`).
- 새 모듈(이름은 사용자 결정): `encoding`(base64 · hex), `hash`(SHA-2 · SHA-3 · BLAKE3 · MD5 · SHA-1, `Hasher`는 `NoCopy` +
  `clone()`, HMAC, 상수 시간 `equal`, `file`), `url`(RFC 3986, 순수 Cyber), `term`(색 · 크기), `glob`(`glob` · `match`).
- `glob`은 처음 `os.glob`이었으나 `os`가 패턴 코드를 실으면 `use os` 시작이 8.0 → 8.9 ms라 따로 뺐다(사용자 결정).
- `path.relative`, `os.hostname` · `home_dir`, `random.uuid4`. 천 단위 구분은 이미 있었다(`fmt(.dec, {sep=','})`).
- Fable 리뷰 두 번을 반영. 남긴 것: Windows `path.relative`의 다른 드라이브(문서에만), `encoding`의 `Buffer[byte]` 오버로드,
  `hash`의 스트리밍 HMAC · BLAKE3 keyed mode, `NO_COLOR`가 `FORCE_COLOR`보다 앞섬(Node는 반대), `url.params()`가 escape 하나에
  전체 실패(Go와 같음), 모듈 이름 `hash`를 가린 변수의 오류 문구가 원인을 말하지 않음.
- environ 고침은 프로세스에서 Io가 처음 만들어질 때만 드러나 behavior 테스트로 재현을 보장하지 못했다(수동 재현으로 확인).


## 2026-12-13 HANDOFF에서 옮김: 빌림 마감 계획 전 세션들과 세션 1

### 완료된 작업 (2026-12-13 네 번째 세션 = 마감 계획 세션 1)

- [x] N-43 남은 꼴 넷 + 조건 오탐 `176ca913`: 갈래 값 안 `&hh.items()[0]`
  (`noteBorrowExpr`의 `callBehindRef`), `&hh.fst().*` · `&hh.efst().name`(`tempCallUnder`가 경로의 `scope` 호출도 봄),
  `hh.elems()[0].tags.span()`(`collectPlaces`가 수신자 아래 호출을 되짚음), 값 전역 `&G.items()[0]` · `?&str(G.fst())`
  (`borrowsIntoGlobalBuffer`가 `_temp` · Span `@index_addr` · 옵션 · 구조체 리터럴을 따라감). 덤으로 전역 리스트를 빌린 갈래 값
  (`Chunk.alias_global_branch` → `noteBranchResult`가 결과 숨은 지역을 `global_take_res`에)과 구조체 리터럴. 조건 오탐은
  `sema_stmt.semaCondExpr`(조건 임시 지역을 조건 끝에 소멸). 시험 12개, `task test` 전체 통과, `.cy` 전후 비교, Fable 리뷰(오탐 둘 ·
  코드 위험 셋) 반영. 결정 `project_alias_exclusivity.md` "`scope` 호출을 거친 빌림의 남은 꼴과 조건 오탐". tars-agent `e7fcced`
- 리뷰 재현: `/private/tmp/claude-501/s/812485939337/scratchpad/review_s1/`(`run.sh`가 HEAD · NEW를 나란히), HEAD 빌드
  `.../scratchpad/head_bin/bin/cyber`(세션 끝나면 사라질 수 있음)
- 그대로 둔 오탐(HEAD와 같음): `show(if (true) G.fst() else G.fst())`('... behind a reference ...', `noteScopeValue`의
  `refAnchored`가 전역을 셈), 마지막 사용 판정이 문자열 글자 안 이름을 셈(N-44 남은 꼴)

### 완료된 작업 (2026-12-13 세 번째 세션, 사용자: N-46 선택)

- [x] N-46 `de7a3a91`: `sema_borrow.checkLoopOwners`. 루프 앞 지역이 루프 안에서 전에 없던 빌림(뿌리 주인 · 필드 · 배타,
  `HeldOwner.field`)을 받고, 루프가 그 지역을 또 부르거나 새 주인을 대입 식 밖에서 부르면 컴파일 오류(루프가 빌린 iterable,
  즉 숨은 지역이 빌린 주인은 예외). 이름 세기는 텍스트(주석 · 문자열 글자 · 리터럴 필드 이름 제외, `codeText`). `scope`
  함수만이 아니라 일반 함수의 use-after-free(`q = t; t = &s2[0]` 뒤 `s2 = {...}`)도 같은 구멍이었다. 시험 9개, `task test`
  1499/1499, `.cy` 1639개 비교(바뀜은 새 시험뿐), Fable 리뷰(구멍 둘 · 오탐 둘) 반영. tars-agent `1987b83`
- 남은 오탐(안전 쪽): `var prev ?&str = none; for xs |&x|: ...prev...; prev = x`, 대입 뒤 바로 `break`, `for 0..ys.len() |i|:
  ... hit = &ys[i]`. 정밀하게 하려면 루프 본문 고정점 검사가 필요(sema가 IR을 내서 지금은 불가). `project_borrow_model.md` 끝 절
- 리뷰 재현: `/private/tmp/claude-501/s/692960997356/scratchpad/review46/`

### 완료된 작업 (2026-12-13 두 번째 세션, 사용자: N-42 재설계 선택)

- [x] N-42 `f850b7de`: 빌림 검사기 전파에 깊은 비트(`Local.borrow_deep`, `BorrowOwner.deep`, `sema_alias.valueDeep`).
  `bindBorrowLocal` · `addFieldBorrowLoan` · `noteBorrowValue` · `noteBorrowLocal` · `declareHiddenLocal`이 싣고
  `checkReturnHops`가 본다. 합류(바깥 지역 재대입은 비트 유지), 루프(`checkLoopDeep`: 루프 앞 지역이 루프 안에서 처음
  깊어지면 오류). `alias_deep_locals` · `AliasHold.deep` 걷어냄. 옛 재현 18개 모두 컴파일 오류, 재대입 오탐 닫힘. 시험 13개,
  `task test` 1490/1490, `.cy` 1637개 전후 비교(바뀜은 새 시험뿐), Fable 리뷰(갈래 재대입 5꼴 · 루프 2꼴) 반영.
  `Local` 크기 64비트 88, 32비트 64(runtime safety). tars-agent `e49406c`
- `deepRef`의 꼴별 갈래는 아직 남아 있다(식 자체의 경로용). `.local` 갈래만 비트를 본다. 걷어낼지는 미정

### 완료된 작업 (이전 세션, 사용자: "continue from the handoff" → 순서 N-44 → N-43 → N-42)

- [x] N-44 `bd2a26eb`: `lastNamingStmt`가 최상위 함수 · 타입 · `const` · `global` · `use` 선언 문장을 건너뜀. 시험
  `alias_local_later_decl.cy`. 리뷰: 건전성 구멍 없음, 남은 오탐은 문장 뒤 주석 · 문자열의 같은 이름(안전 쪽)
- [x] N-43 일부 `72eb2a9a`: `&hh.items()[0]`(숨은 `_temp`를 `Chunk.alias_temp_src`로 되짚음), `?&str(hh.fst())` ·
  `?&str(&hh.items()[0])` · `?W(W{p=hh.fst()})`(`Option.@init` 인자). trait 꼴은 기존 trait 컴파일 오류. 시험 7개.
  `task test` 1474/1474, 저장소 `.cy` 1621개 비교(바뀜은 새 시험뿐). tars-agent `1c4963b`(TODO)
- [x] N-45 `fa8633db`: `Span.@index_addr`의 `Ptr[T]` 결과에 span이 빌린 주인을 잇는다(`sema_access.semaIndexExpr`, 빌림을
  가진 span 지역은 건너뜀). 원인은 `_temp`가 아니었다(`sp := xs.span(); r := &sp[0]`도 뚫림). 시험 3개, `task test`
  1477/1477, `.cy` 비교(바뀜은 새 시험뿐), Fable 리뷰의 오탐(안쪽 블록 span 지역) 반영. tars-agent `1cad6cf`
- 주의: 대기 루프에 `pgrep -f "zig build test"`를 쓰면 루프 자신의 명령줄과 일치해 끝나지 않는다. 다른 세션이 같은
  머신에서 테스트를 돌리면 `task test`가 10분을 넘는다
- 리뷰 재현(세션 끝나면 사라질 수 있음): `/private/tmp/claude-501/s/968447720325/scratchpad/review43/`(N-43 남은 꼴 ·
  N-45), `review42/`(N-42 옛 재현 복사본)


## 2026-12-13 HANDOFF에서 옮김: 빌림 마감 계획 세션 2와 계획 원문

## 완료된 작업 (2026-12-13 다섯 번째 세션 = 마감 계획 세션 2)

- [x] N-47 · N-48 `03d891f1`: unwrap 캡처(`semaCaptureUnwrap`)와 호출 인자(`markCallArgs`의 `borrowsIntoGlobalBufferByLocal`)의
  전역 버퍼 빌림은 컴파일 오류, 갈래 값 span의 원소(`keptPlaces`가 앵커 없는 자리를 먼저 버림) · 순회(`markLoopBranches`)는 표시.
  덤으로 `take(G.get_or_put(k, v))`. 세션 1이 받아들인 `show(if (c) &G.items()[0] else ...)`는 같은 구멍이라 이제 오류
- [x] Fable 리뷰 → N-49 · N-50 · N-51 `0a8f10ee`: 감싼 갈래 iterable(`readsBranchResult`), 전역 원소 span 순회와 `for` 머리의
  전역 버퍼 규칙(`globalBufferRoot`), 갈래 결과 `_temp` 사본 되짚기(`noteTempSrc`) · 전역 자리 갈래(`global_place_res`),
  `gg := &G`를 지역이 사는 동안 표시(`keptAnchor`)
- [x] 재리뷰 + 자동 보안 리뷰 → `332715c5`: `root` 버그, 표시할 수 없는 갈래 iterable(`global_unmarked_res`), 루프가 전역 전체를
  표시하던 오탐(`markLoopGlobalCall`), 마지막 사용 판정이 주석 · 문자열 속 이름을 세던 것(`lastNamingStmt` + `codeText`),
  `[N]T` 전역 원소. 시험 18개, `task test` 1526/1526. 저장소 `.cy` 1674개 전후 비교(재리뷰, `0a8f10ee` 기준)에서 바뀐 것은 새 시험뿐.
  tars-agent `a741aa9`. 결정 `project_alias_exclusivity.md` "전역 리스트를 빌린 캡처 · 인자와 갈래 값 span"
- 리뷰 재현: `/private/tmp/claude-501/s/633146590851/scratchpad/review_s2/`, `review_s3/`(`pre.cy` + `<이름>.body`), 세션 끝나면
  사라질 수 있음. 꼴은 등록부 N-49 ~ N-53 행에 적었다
- 하지 못한 세션 2 항목: `prev` 꼴 오탐, 대입 뒤 `break`, 안전 쪽 오탐 판정, `deepRef` 갈래 결정(아래 세션 3에 옮김)



## 마감 계획 (세 세션, 사용자 결정 2026-12-13)

목표는 지금 열린 빌림 목록을 닫고 규칙을 문서(`docs.md` · 결정 문서)로 확정하는 것이다. 리뷰가 새 구멍을 찾으면(지금까지
리뷰마다 한두 개) 등록부에 N-번호로 올리고, 같은 세션에 닫을 수 있으면 닫고 아니면 다음 세션 목록 앞에 넣는다. 세션마다 끝에
HANDOFF를 갱신하고 계획 대비 진행을 적는다.

### 세션 1 · 2: 끝 (위 "완료된 작업", 앞 세션은 `docs/history/handoff-archive-2026-12.md` 끝 절)

계획 대비: 세션 2는 N-47 · N-48을 닫았지만 리뷰 두 번이 같은 계열(전역 · 갈래 값을 거친 빌림)에서 N-49 ~ N-53을 더 찾았다.
셋은 닫았고 둘(N-52 · N-53)이 남았다. 오탐 정리 항목은 손대지 못했다. 이 계열은 꼴 대조라 리뷰마다 새 꼴이 나온다
(N-42 때와 같은 양상). 세션 3에서 N-52 · N-53을 닫은 뒤에도 리뷰가 또 찾으면, 남은 꼴을 등록부 · 문서에 한계로 확정하고
스펙 확정으로 넘어가는 편이 계획 안에 끝내는 길이다.

### 세션 3: N-52 · N-53 + 남은 세션 2 항목 + trait span `for` + 스펙 확정 + verify

- [ ] N-52: 표시된 전역 리스트 원소의 통째 대입(`G.es[0] = E{...}`)에 쓰기 표시 검사(`checkWrite`가 원소 자리를 보게).
  재현 `review_s3/k01` · `k03` · `j15`
- [ ] N-53: 전역 자리 빌림의 남은 흐름. 갈래 값 지역 바인딩(`gg := if (c) &G else &G`: `noteBorrowExpr`가 `keptAnchor`로
  기록하면 `keptPlaces` 되돌아가기가 줍는다, 단 `checkBranchArg` 오탐 주의), 다중 선언 `_multi`, 호출 없는 갈래 경로의 빌림 순회,
  중첩 갈래(`borrowsGlobalPlace`가 `.local`을 따라가게), 옵션 갈래 `.?`(N-50 `k09`), 클로저 캡처 · out 매개변수(한계로 남길 후보)
- [ ] `var prev ?&str = none; for xs |&x|: ...prev...; prev = x` 받아들이기. 안: 얻은 주인을 바깥 문장의 숨은 지역(`_iterable`)이
  루프 내내 빌리고(`heldByHidden`), 그 루프 안에서 다른 루프 앞 지역에 빌림을 담는 대입이 없고(앞뒤 모두), `scope` 함수면 주인이
  `scope` 매개변수일 때만 허용. 위험: 루프 첫 패스에서 `prev`는 빌림이 없는 것으로 보여 그 사본(`keep = prev`)이 숨는다. 대입마다
  루프 앞 지역에 빌림 타입을 쓰는 기록이 필요(`checkLoopOwners`는 얻은 주인이 있을 때만 불림). `&&` 인자로 빌림을 담는 호출도 막아야 함
- [ ] 대입 뒤 바로 `break`하는 꼴(`found = y; ...; break`) 완화 여부
- [ ] 오탐(안전 쪽) 정리할지 판정: `ident(if (c) &h.xs[0] else first_of(&h))`, 조건 안 갈래 값 과포함, 재대입한 깊은 지역,
  읽기만 하는 `cfg := &Config` 동안의 `Config` 변경 panic(N-51), 갈래 안 길이만 읽은 안쪽 갈래 표시(`review_s2/m05`),
  `get_or_put` 결과의 프로그램 메서드 호출 오류(`review_s2/d04`)
- [ ] `deepRef`의 꼴별 갈래(식 자체 경로용)를 남길지 걷어낼지 결정
- [ ] N-43 trait span `for`(`for d.items() |x|`): 런타임에 `heap.Trait.impl`의 객체 주소와 헤더 type id의 크기로 표시하는 안.
  안 되면 지금처럼 남기고 등록부 · 문서에 한계로 확정
- [ ] 스펙 확정: `docs.md` 빌림 절(Borrows · Changing a borrowed place through another name · Scope borrows, 전역 맵 절의
  전역 버퍼 문단)을 한 번 읽고 규칙이 빠짐없이 · 모순 없이 적혔는지 정리. `project_borrow_model.md` · `project_alias_exclusivity.md`
  남은 구멍 절 갱신, 등록부 N-행 상태 정리, `agent-guide.md` 영향 확인
- [ ] 전체 `task verify`(마지막은 `e1d3da6d`), tars-agent TODO, cyber.nvim 영향(문법 변경 없으면 없음)

## 2026-12-13 일곱 번째 세션에 옮긴 것: 세션 3(빌림 마감) 완료 절

### 완료된 작업 (2026-12-13 여섯 번째 세션 = 마감 계획 세션 3, 빌림 마감 끝)

세션 2 원문과 계획 원문은 `docs/history/handoff-archive-2026-12.md` 끝 절.

- [x] N-52 `dd188507`: 리스트 원소 통째 대입(`@set_index` 경로)에 `checkWrite`
- [x] N-53 `abb9f924` + 리뷰 반영 `fae3fff6`: 전역 자리를 빌린 갈래 값 · 다중 선언 · `&&` 매개변수 쓰기 · 갈래 값 순회를 표시
  (`Chunk.alias_global_created`는 갈래 값만), 안쪽 · 옵션 갈래 인자는 컴파일 오류, 표시를 가진 지역의 lambda 캡처는 컴파일 오류,
  callee의 `out.p = &G`는 컴파일 오류
- [x] N-54 · N-55 `a17fdde6`: 참조 수신자 리스트 원소(`p[0]` of `p ^[]E`)의 앵커, 호출 결과 span 원소 통째 대입은 컴파일 오류
- [x] 완화: 앞 원소 기억(`prev`, `loopKeepsHeldBorrow`) `fae3fff6`, 대입 바로 뒤 `break`(`followedByBreak`) `f80ab62c`
- [x] 판정 · 스펙 확정 `f80ab62c`: 안전 쪽 오탐 · `deepRef` · N-43 trait span 순회는 한계로(`project_alias_exclusivity.md`
  "마감 판정"), `docs.md` 빌림 절 점검(낡은 문장 · 빠진 규칙 · 한계 목록 · 인용 형식) 반영
- [x] 세션 3 리뷰 반영 `202b4af2`(`task test` 1548/1548, `task verify` 16단계 rc=0): `refTarget` 회귀(`^T` 필드 슬롯 표시) → `cloneAnchor`, 한 대입의 주인 둘, 참조 목록
  순회의 완화 제외, `o := &&out.*; o.p = &G`
- Fable 리뷰 넷(N-52, N-53, N-54 · N-55 · `prev`) + 스펙 점검 + 자동 보안 리뷰(2번 `scope` 호출 갈래는 해당 없음 확인, 1번
  텍스트 판정은 리뷰가 깨지 못함). 재현: `/private/tmp/claude-501/review_s4/`, `review_s5/r/`, `review_s6/r/`
- tars-agent `cf3befc` · `5dd118d`(TODO), cyber.nvim 영향 없음(문법 변경 없음)
- 열린 채 남긴 것(등록부): N-56(`[]T` 사본 버퍼 공유, 1.0 전 설계 항목), N-57(참조 목록 빌림 순회 뒤 다른 참조로 변경),
  N-58(다중 대입 재묶음 컴파일러 panic), N-54의 `getRef()[0] = v`, 조건 인자 안쪽 갈래 오탐

## 완료된 작업 (2026-12-13 일곱 번째 세션: N-58 · 전수 비교 · std 묶음)

세션 3(빌림 마감) 완료 절은 `docs/history/handoff-archive-2026-12.md` 끝 절로 옮겼다.

- [x] N-58 `ed282b79`: 다중 대입의 숨은 지역 `_multi`가 주인 없이 전역 빌림을 받으면 `borrowOwner`가 주인으로 치지 않는다
  (`sema_assign.isOwnerlessMultiTemp`). 리뷰 반영 `b6bd8785`: `_multi`를 선언처럼 `checkBindBorrow`, `PlaceSubst.orig`로
  `out.p, n = &G, 1` 검사, 필드 대입 `w.p = &G.xs[0]`(기존 UAF) 컴파일 오류. 2차 `3e24f513`: 두 번째 이후 `scope` 인자를
  따라감(`pick2(1, &G.xs[0])`, 기존 UAF), 다중 선언의 임시값 빌림 거부. `&W` 수신자 `w.set(&G.xs[0])` 거부는 유지(`&W`
  메서드도 빌림 필드를 쓴다). 리뷰 재현 `/private/tmp/claude-501/review_n58/r/`, `review_n58b/r/`
- [x] 전수 비교(`332715c5` 대 `ed282b79`, 이어 `b6bd8785`): 저장소 `.cy` 1702개를 `cyber compile`. 차이는 세션 1 ~ 3과 N-58의
  의도한 시험 11개뿐. 회귀 없음. `meta/type.cy`의 compile 덤프 panic은 기준에서도 같다(아래 작은 할 일)
- [x] std 묶음 `6d5218e2`(결정 `project_seq_access_args.md`): `first()`(빈 목록 panic) · `get(i) -> ?T` · `count(pred)`를
  `Slice` · `Array` · `[&]T` · `[&const]T`에, 모든 enum 값의 `e.name()`(`EnumFns :: name(e E)`), `os.parse_args`의 `--` ·
  모르는 옵션 종료 코드 2(깨지는 변경) · `parse_args(opts, cmd_args)`. `cbindgen.cy`는 `-clang=<arg>`
- [x] std 리뷰 반영: 백틱 case의 ``E.`return`.name()`` 'Error: Unexpected'(`sema_expr.zig` accessExpr), `parse_args` 수
  판정을 `float.parse`로 · 문구 `escape()` · `--min=3` 힌트, `ip_country.cy`의 낡은 검사 삭제, 문서. 리뷰 재현
  `/private/tmp/claude-501/review_std/r/`
- tars-agent `c459ada`(TODO 두 항목), cyber.nvim 영향 없음

## 2026-12-18 HANDOFF에서 옮김: MIR 1단계 · 2단계 인라인까지의 완료 절

## 완료된 작업 (2026-12-17 밤: MIR 2단계 인라인)

사용자 결정(2026-12-17): 1단계 완료 점검 대신 2단계로, 인라인부터. 계획 8절 "2단계 ... 첫 조각".

- [x] `e27b840f` lowering 중 인라인(`mir_lower.lowerInline`, 조건은 트리와 같음). callee pad → 호출 pad 사슬, `inline_sites` 구간은
  `mir_bc.enterSite`. 인라인 켠 `-Dmir`에서 예제 셋의 모든 함수가 MIR로 간다. 시험 `functions/inline_cancel.cy`. 세 빌드 전체 시험 ·
  `task verify` 통과, Fable 리뷰 버그 없음(트리만의 N-96 등록)
- 명령 수는 트리 대비 +6 ~ +13%(매개변수 · 반환 임시의 `mov` 사슬, `&local` 인자 바인딩 없음). 다음 조각 복사 전파가 없앨 몫
- 측정(ReleaseSafe): 본문 시간 for +42% · heap +28% · fiber +21% · fib +17% · alloc +13%, `cyber compile` fmt +24% · port_scanner +32%.
  `-Dmir`을 기본으로 켜기 전에 복사 전파가 필수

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

## 1단계 진행 기록 (HANDOFF "지금 하던 일: 중간 IR(MIR) 도입"에서 옮김)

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


## 완료된 작업 (2026-12-17 밤 ~ 12-18: MIR 2단계 복사 전파, 2026-12-18 기본 전환 때 옮김)

계획 8절 "둘째 조각" ~ "컴파일 시간(2026-12-17)". 복사 전파는 MIR을 고쳐 쓰지 않고 레지스터 배정에서 한다.

- [x] `58c8bc30` · `377941b5` 레지스터 합치기(`src/mir_coalesce.zig`, 값 활성 · Chaitin 간섭 · union-find, lead가 hull 범위)
- [x] `b8ebe864` · `5489db9a` 호출 칸 배치(`Gen.wantFrameSlots` · `frameStart`, 인자 · 목적지를 프레임 칸에 바로). 리뷰 회귀(주소 잡힌
  목적지) 고침, 공통 N-97(`^Generator` 반환 칸 크기) 고침, 트리만의 N-98 등록. 시험 `concurrency/generator_returned_by_func.cy`,
  `functions/call_dest_address.cy`(MIR 빌드만, `test_config.mir`)
- [x] `4b6f3102` · `5a774ac7` 주소 전달(`src/mir_opt.zig` `forwardAddrs`, `p.*.f` → `x.f`, x 저장소 must-live일 때만)
- [x] `7fee2119` 두 패스의 컴파일 시간 줄이기(바이트코드 같음, Fable 리뷰 차이 0)
- 결과(ReleaseSafe): 본문 시간 모두 1단계보다 낫고 트리 대비 fib −2% · for −9% · heap −10% · alloc +1% · fiber +2%. `cyber compile`
  1단계 대비 fmt +9% · port_scanner +14%(트리 대비 +35% · +49%), 예산 5% 밖. 세 빌드 전체 시험 통과, 조각마다 Fable 리뷰 반영

## 다음 할 일 (MIR 2단계)

1. 컴파일 시간: 예산 안에 들었다(계획 8절 "컴파일 시간 셋째"). 1단계 대비 port_scanner +4.8%, fmt +2.5%. 여유가 작으니 새 패스를
   더할 때마다 `cyber compile` 두 예제를 1단계 커밋 `8515b50d` 빌드와 같은 실행의 hyperfine으로 잰다. 더 줄일 곳은 합치기 자체와 주소 전달
2. 남은 복사(2026-12-18 오후, 계획 8절 "남은 복사 줄이기"): 파라미터 묶음의 단일 포인터 배치(`sameLayout`), 인라인 인자를
   매개변수에 바로 계산, 필드 하나 struct `init`을 복사로(`wrapOf`). fiber 19.8 → 19.5 ms(트리 19.4), fib 20.1 → 19.6. 남은 것은 인라인된
   몸체 안 호출의 인자 칸 배치(선형 스캔이 프레임 시작을 너무 일찍 정함, `copy_str` 뒤 `mov_3`). 앞 진단의 "+2%"는 합치기 전 빌드로 낸 것이었다
   (`zig-out-mir`는 쓰기 전에 다시 빌드할 것)
3. SROA(`project_bc_register_fields.md`, `fold_rec_offset`), 그리고 bc_gen의 같은 최적화 지우기
4. `goto`만 있는 블록 이어 붙이기(계획 4절 2단계 3번의 남은 몫): 점프 사슬이 fmt 45개(트리 530)뿐이라 미룸

## 완료된 작업 (2026-12-18: MIR 기본 전환) (2026-12-21 HANDOFF 정리 때 옮김)

계획 8절 "남은 복사 줄이기" · "기본 전환", 결정 `project_mid_ir.md` "진행" 끝.

- [x] `efc4409b` 남은 복사 줄이기(파라미터 묶음의 단일 포인터 배치, 인라인 인자를 매개변수에 바로, 필드 하나 struct `init`)
- [x] 컴파일 시간 진단: 트리 대비 startup +9.4%(`use os` + `print(1)` 9.1 → 9.9 ms), `cyber compile` port_scanner +37%, fmt +26%.
  더 든 시간이 내리기 · 배정 · 합치기 · 방출에 고루 퍼져 5%는 미세 최적화로 닿지 않는다. 빈 `goto` 블록 정리는 블록 30% 감소에
  시간 ±1%라 버림
- [x] 사용자 결정: 1단계 예산을 startup +10% 이하로 조정, `-Dmir`를 기본으로(`build.zig`). 트리는 `-Dmir=false`. verify에 17단계
  (`-Dmir=false` ReleaseSafe 시험)를 더함. `functions/call_dest_address.cy`는 64비트에서만. 17단계 전 16단계 통과, wasm behavior
  1,509 통과. Fable 리뷰: 코드 결함 없음(할당 실패 퍼즈 crash 0 · leak 0 포함), 시험 공백과 낡은 문서를 반영

## 완료된 작업 (2026-12-18: wasm32 덮기, `36e4439c`) (2026-12-21 HANDOFF 정리 때 옮김)

- [x] `mir_lower.isWord`(8 또는 `ptr_bytes`)로 포인터 · 빌림 · 함수 포인터 · zero-union 판정을 넓힘, 위 절반 포인터 필드의 `p.*`
  (`mir_bc.locate`), 포인터 → 정수 `zext`. wasm 대체 675 → 0(코퍼스 전체에서 네이티브와 같은 2개)
- [x] 드러난 N-99(트리 · MIR 공통): 4바이트 포인터 비교 · `is_zero` · `UnwrapNZ`가 레지스터 위 절반까지 봄. `pushCmp` zext,
  `bc_emit.push_is_zero`, VM `(uintptr_t)`. `memory/move_scope.cy`가 wasm MIR에서만 실패해 찾음
- [x] 시험: 네이티브 `task test`, 예제 67개 정규화 바이트코드 HEAD와 같음, wasm MIR · `-Dmir=false`의 behavior(1,510) · cli · lib ·
  trace 통과
- [x] Fable 리뷰: 새 결함 없음(오염 VM으로 위 절반 소비자 전수 확인). 반영: VM `ReleaseOpt`도 `uintptr_t`, `@unsafeCast(int, p)`가
  모든 포인터를 `zext`, `const_16` 서술 바로잡음(칸 전체를 씀, 부분 쓰기는 `const_32`와 호스트 반환)
- [x] `task verify` 17단계 통과(`dee91285`)

## 다음 할 일 (MIR) (2026-12-21 HANDOFF 정리 때 옮김)

계획 4절 "1단계 마감 마일스톤"(사용자 지시 2026-12-18: 마일스톤에 리팩토링을 넣어 진행). 기록은 계획 8절 끝.

- [x] M1 `ffc30e99` 드라이버 `codegen.zig`, 인라인 정책 `inline_policy.zig`
- [x] M2 `75ee2136` 트리 레지스터 할당 층을 `bc_emit.zig` → `bc_gen.zig`
- [x] M3 `6bb25865` MIR 주석이 트리 함수 대신 규칙을 적음
- [x] M1 ~ M3 `task verify` 17단계 통과, Fable 리뷰 반영(`Block`을 `bc_emit`로 되돌림, 주석 정확도). M5 때 지울 목록은 계획 8절 끝
- [x] M4 'large operand before a call' 대체 제거(`2f05d0ad` · `5aac719c` · 뒤 커밋). 코퍼스 대체 0(프레임 한도 대체 제외)
- [x] M4c `58d8e79c` · `4e0774df`: 호출을 가로지르는 지역도 분석, 인자 칸 예약(`PendingSlot`), 배정 정책 넷을 차례로 시도
  (`mir_bc.policies`). 알려진 꼴에서 'frame too large' 대체 0(트리도 거부하는 것만 남음). Fable 리뷰 반영(실행 차이 0, 예약 ·
  주소 지역 규칙의 회귀를 정책 시도로). 기록은 계획 8절 끝 "1단계 마감 M4c · M4b"
- [x] M4b B1 ~ B5 `acfa7f09`: never 식 · 크기 0 값은 MIR로, 몸체 없는 마지막 case · `else` 앞 case와 `cunion` · `[..N]T`의 `==`는
  sema 오류. 시험 6개. Fable 리뷰 반영(`^P{.., y=panic()}` crash 고침, 재시도 경로 시험 `call_frame_policy_1` · `_2`)
- [x] M4b 감사(2026-12-19): 112곳을 갈래마다 가름. 닿는 것(`func_ptr` 0 상수, `&[..N]T` → `Ptr[T]`, 호출 아닌 `never` 값,
  크기 0 값, trace 없는 빌드의 망라 `switch` 끝)은 덮고 시험 8개. Fable 리뷰 반영. 코퍼스 1,787개의 대체는 trace 있는 · 없는 빌드
  모두 n85 재현 둘(트리도 실패)과 트리도 거부하는 'frame too large'만. 기록은 계획 8절 끝 "M4b 감사"
- [x] n85 `0a58d3f7`(N-85): 람다가 잡은 `^T` · 빌림에 대입 · 그 변수 자체의 빌림을 sema 오류로(값 캡처와 같은 규칙), `setCaptured`
  IR 삭제. 시험 5개. Fable은 한도(12-20 15시 초기화)라 기본 모델 서브에이전트 리뷰 2회 반영(필드 기본값 람다의 전역 대입 회귀,
  `switch n:` · `&OpaqueFunc` 인자의 잡은 값은 사본으로 읽음). 원하면 한도 뒤 Fable 리뷰를 한 번 더
- [x] M5 트리 삭제 `8086228f`(2026-12-20): `bc_gen.zig` · `-Dmir` · verify 17단계 · `test_config.mir` · `chunk.zig` 트리 상태를
  지움. `error.MirUnsupported`는 'Internal error: the code generator does not cover ...'(가장 안쪽 노드), 모든 정책이 넘치는
  프레임은 'too large' 컴파일 오류. 감사가 놓친 `.extern_` 몸체(`#[extern] fn`)를 MIR로. `task test` 통과, 코퍼스 1,800개
  Debug · ReleaseSafe 내부 오류 0. 기록은 계획 8절 끝 "M5"
  - [x] `task verify` 16단계 통과, 기본 모델 서브에이전트 리뷰 반영(템플릿 인스턴스의 'too large' 위치, 낡은 문서)
  - [x] 늦은 Fable 리뷰(2026-12-20): 아래 "늦은 Fable 리뷰" 절

## 완료된 작업 (2026-12-21: N-120, 예제 `tree_size.cy`) (2026-12-21 HANDOFF 정리 때 옮김)

- [x] N-120: `undef`로 선언한 관리 타입 지역은 첫 대입 전까지 값 없음(`aa460ec8`, push됨)
- [x] 예제 `tree_size.cy`(재귀 `s.spawn` 디렉터리 크기, `Scope.new()` + `timeout` + `join`), docs.md 관용구 두 개
- [x] N-122: 조상 취소 체인(`FutureSyncState.parent`), 먼저 취소된 future의 `await`는 취소를 기다림
- [x] N-123: `|&&d|` 캡처 추가 + 복사 캡처 필드 대입 오류(사용자 결정 2026-12-21). 파서 풀기(`desugarForExBorrow`), `Local.elem_copy`

## 완료된 작업 (2026-12-21: `s.spawn` 2단계, 협력 취소) (2026-12-21 HANDOFF 정리 때 옮김)

결정 `project_scope_spawn.md`("2단계 구현 기록", 미결정 1을 panic으로 정함). 오류 · 데드라인 · `abort`에서 scope가 스레드를
기다리는 자리에서 취소한다. 진입을 스레드 위 `Scope`의 fiber로 돌리고, 요청은 `cancel_after` 마감처럼 들어간다.

- [x] 런타임(`FutureSyncState.cancel` · `cancelled`, 상태 7, `ScopeQueue.cancel_src` · `thread_entry`, `@scope_cancel_threads` ·
  `@scope_link_cancel` · `@thread_cancelled` · `@offload_blocking`, `helpQueue`), `core.cy` 진입 래퍼
- [x] 시험 `scope_spawn_cancel.cy`(24개 동시 실행 통과) · `scope_spawn_cancel_panic.cy`, 1단계 시험 셋을 새 동작으로
- [x] Fable 리뷰 반영(돕기가 취소를 막음, `os.cmd` · `http`가 scope 밖으로 샘, 시험의 시간 가정, 오류 뒤 `s.spawn`)
- [x] Fable 재검토 반영(돕기를 끈 대기가 풀 포화 때 교착: `Pool.workersCanTake`, `fibers_wait`도 자리를 내줌, 중첩 fiber의
  명령은 문서에 한정)
- [x] 문서: docs.md, unreleased, agent-guide, api.json, tars-agent 스펙 · TODO
- [x] `task verify` 16단계 통과 뒤 커밋

## 완료된 작업 (2026-12-20: `s.spawn` 1단계) (2026-12-21 HANDOFF 정리 때 옮김)

결정 `project_scope_spawn.md`("1단계 구현 기록"). scope 블록 · `Scope`의 스레드, 엄격 합류, `E!T` 오류 전파, 합류 지점 panic,
빌림 거부.

- [x] 런타임(`FutureSyncState.ended` · `outcome` · `scope_seen`, `ScopeQueue.threads`, `pollScopeThreads`, `scope_wait` ·
  `Fiber.wait_ready` · `Fiber.waiting`), `core.cy` `Scope.spawn` · `run`, sema, 파서(`spawn`을 메서드 · `.` 뒤 이름으로)
- [x] 시험 `concurrency/scope_spawn*.cy` 5개, lib `limits.zig`(fuel로 멈춘 scope 스레드), tree-sitter corpus. `task test` · `task
  test:lib` 통과
- [x] Fable 리뷰 반영(취소되는 fiber의 scope 대기, `waiting()`, 끝난 스레드 카운트, fuel 정지, `-> error` 진입)
- [x] 문서: docs.md "Threads in a scope" · Overview 예제, unreleased, agent-guide, api.json, tars-agent `a52fa8c`
- [x] `task verify` 16단계 중 14단계 통과. 03 · 04는 기존 결함 N-121(peg interrupt lib 시험이 가끔 Bus error · 멈춤, HEAD에서도 재현) 하나로만 실패
- 함께 찾은 기존 결함 N-120(`var x T = undef` 뒤 관리 값 대입이 옛 값을 해제), 2026-12-21 닫힘
- [x] N-121 고침(2026-12-21): 버퍼 할당(`@new_buffer_undef`)이 길이를 함께 쓴다. 호스트 호출 직후의 정지가 길이 없는 버퍼를 sweep에 남겼다. lib 회귀 시험, Fable 리뷰 반영

## 완료된 작업 (2026-12-20: PR #13과 늦은 Fable 리뷰) (2026-12-21 HANDOFF 정리 때 옮김)

- [x] PR #13(예제 `monads.cy` · `parser_monad.cy` · `typed_errors.cy`) 병합 `a7f00158`, 번호를 N-109 · N-110으로
- [x] `9a457265` N-110(`Func` 직접 캡처가 `OpaqueFunc`), N-109(`^Func` 상자 누수: 상자 표시를 `types.boxMarkedByRef`로),
  `parser_monad.cy` 우회 제거. `f7fb74aa` docs.md `const` 파라미터 절에 상태 타입 · 타입 생성자 enum 예
- [x] `9866df28` Fable 리뷰 반영: `Object.downcast(^Func)` 회귀. N-111(`Func` 파라미터의 `generator fn` double free) 열림 등록
- [x] 늦은 Fable 리뷰 셋(M5 `8086228f`, N-85 `0a58d3f7` · `ae824b5a`, FFI `622de9d4` · `e76d3d18` · `8fd62b17`) 반영 `22dda5e3`:
  N-112 락 livelock, N-113 몸체 있는 extern 진입점은 컴파일 오류(깨지는 변경), N-114 큰 `spawn` 인자, N-115 · N-116 extern 몸체
  `?T` · `!T` C 코드, N-117 M5 회귀(호출 결과 필드 임시값), N-118 `breakpoint`, N-119 잡은 참조의 `&&p.x`. 그 리뷰 `5bce8b33`
- [x] N-77 · N-108(2026-12-20): C 콜백 안의 스택 성장 · panic · 중단. 호스트 호출 뒤 fp를 오프셋으로 다시 읽음(`vm.c`
  `CALL_HOST`, `thread.zig` 호스트 갈래 셋, `ffi_tramp.callSlot`, C 연결 코드 `cgen.genWriteRet`), `callFunc2` 프레임의 호출자는
  호스트 프레임(`FrameInfo.prev_context`, `ret_flag`), `host_call_func`는 `callFunc3(.., false)`: panic은 보고 뒤 종료 코드 1,
  중단은 fiber를 떠나 C에 0을 돌려주고 `CALL_HOST`가 돌아오자마자 멈춤. 시험 `ffi/ffi.cy` 끝, `cli.zig` 'A stop in a C
  callback ...'. Fable 리뷰 2회 반영. 남은 제약: C가 콜백을 가로질러 쥔 VM 지역 포인터(문서화), 함수 값 경로의 중단은 다음
  검사점에서
- [x] N-111(2026-12-20): `semaGeneratorPrologue`가 `isRefPointer()`만 retain하던 것을 `isObjectLike()`로(제너레이터는 끝에서
  객체 같은 파라미터를 모두 푼다). 시험 `concurrency/generator_func_param.cy`. Fable 리뷰 결함 없음(주석만). 남은 제약:
  제너레이터 안 `Func` · `^T` 파라미터의 `move` · 재대입은 일반 함수 문구의 컴파일 오류(이제 소유하므로 허용할 수 있음)

## 완료된 작업 (2026-12-20: 열린 결함 정리) (2026-12-21 HANDOFF 정리 때 옮김)

- [x] `622de9d4` N-104 · N-105: 몸체 있는 `#[extern]` 함수의 직접 호출은 `call`로 VM 몸체를(`bc_emit.pushCall`, 정적
  재배치는 `finishAll`), void 몸체의 C 연결 코드(`cgen.genExternToVmFunc`). 리뷰: 새 결함 없음
- [x] `e76d3d18` N-100: `growStackPrecise`가 base 없는 fiber 뿌리 프레임(오프셋 0)의 base를 셈. 시험
  `concurrency/fiber_entry_stack_grow.cy`. 리뷰: 결함 없음(Debug · ReleaseSafe 재현 9개)
- [x] `8fd62b17` N-106(extern 함수를 `spawn` · `fiber` 진입점으로 쓰면 C 디스패치가 안 묶임, `core.call`) · N-107(`await`가
  spawn 작업을 기다리는 OS 스레드에서 돌린 뒤 `vmc.cur_thread`가 남아 C 콜백 segfault, `exec_auto`가 되돌림)
  - [x] `task verify` 16단계 통과, 서브에이전트 리뷰 결함 없음. 동작 변화: eval이 끝나면 `cur_thread`가 비어, C가 eval 밖에서
    몸체 있는 extern을 부르면 'expected existing thread.'(docs.md FFI 절에 제약으로 적음)
  - [x] 늦은 Fable 리뷰(2026-12-20): 아래 "늦은 Fable 리뷰" 절
- 주의: `task test FILTER=ffi/`는 0개를 돈다(FFI 케이스는 `test "FFI."` 안). `zig-out/bin/cyber src/test/ffi/ffi.cy`로 직접 돌린다

후보(미재현, N-100 리뷰): `callFunc`가 `ensureTotalStackCapacity` → `growStackPrecise`를 부르면 pc가 `CHK_STK` · `GEN_*`가 아니라
`unreachable`에 닿을 수 있음.

그 밖의 2단계 잔여(마일스톤 밖, 작음):

1. 남은 복사: 인라인된 몸체 안 호출의 인자 칸 배치(선형 스캔이 프레임 시작을 너무 일찍 정함, `copy_str` 뒤 `mov_3`). 트리도 같은
   자리에서 옮겨 이득이 작다
2. 컴파일 시간을 더 줄일 곳(예산 안이지만 여유 0.6%p): 호출 지점 포인터 배치(`setSiteLayout` · `mark_stack_ptr_regs`가 트리의 3배),
   `Type.size` 반복 호출, 합치기. 기준은 `8086228f^`(트리가 남은 마지막 커밋)의 `-Dmir=false` 빌드와 같은 실행의 hyperfine,
   프로파일은 `src/tools/profile/record.sh`
3. 3단계(데이터 흐름 틀, 이동 · drop 정리)는 계획 4절. 시작 전에 열린 질문 7절 2 · 3을 사용자에게 묻는다
4. `bc_emit.zig`에 남은 트리 시절 구조: `GenValue` · `genConstInt`, `Proc`당 `Block`(`pushBlock` · `popBlock`), `bc_local_map`(이제
   파라미터 칸만). MIR에 맞게 줄일 수 있다

## 지금 하던 일: 중간 IR(MIR) 도입 (2026-12-21 HANDOFF 정리 때 옮김)

사용자가 2026-12-14에 시작을 지시했다. 결정 `docs/decisions/project_mid_ir.md`, 계획과 단계별 기록
`docs/specs/2026-12-14-mid-ir-plan.md`(8절). 코드 이름 `mir`(사용자 결정).

- [x] 0단계: 기준선(`src/tools/bench_baseline.sh`), `bc_gen.zig` → 트리 순회 + `bc_emit.zig`(방출기) 분리(67개 예제의
  정규화 바이트코드 같음), 정규화 덤프 `src/tools/bc_norm.py`, `src/mir.zig`(모델 · 출력기 · 검증기) + `lib_test/mir.zig`
- [x] 1 · 2단계(인라인 · 복사 전파): `src/mir_lower.zig` · `src/mir_bc.zig` · `src/mir_coalesce.zig` · `src/mir_opt.zig`.
  2026-12-18부터 기본, 2026-12-20 트리 경로를 지워 유일한 경로(M5).

- 확인 명령
  - 빌드: 인라인 없이는 `-Dno-inline`. 트리 경로와 비교하려면 `8086228f^`를 worktree로 빌드(`-Dmir=false`).
  - 덮은 범위: 못 내리는 꼴은 'Internal error: the code generator does not cover <사유>' 컴파일 오류.
  - 생성 코드 비교: 같은 최적화 모드로 두 바이너리의 `cyber compile examples/X.cy` 뒤 `python3 src/tools/bc_norm.py diff A B`.
  - 시험: `task test`, `zig build test -Dno-inline`. 시간: `src/tools/bench_baseline.sh <ReleaseSafe cyber> <out>`, 기준선은 계획 8절 표.
  - trace 빌드는 내린 몸체마다 `mir.verify`가 돌고, 어긋나면 MIR 덤프와 함께 panic한다.
- 포인터 배치는 `mir_bc.setSiteLayout`이 지점의 may-live 지역 타입으로 만든다(`bc_emit.zig`의 `mark_stack_ptr_regs` ·
  `push_site_ptr_layout`).
- 같은 날 검토만 한 것: `project_jit_gate.md`(JIT는 관문만), `project_general_purpose.md`(범용화 우선순위)

## 지난 일: karan Networking 범주 (2026-12-21 HANDOFF 정리 때 옮김)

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

## 2026-12-24에 옮긴 항목 (0.5.15 릴리스)

- [x] 실제 x86_64 Windows PC에서 `File.@send` 점검(2026-12-23, 끝): `concurrency/spawn_send_file.cy`가 Debug · ReleaseSafe에서 30번씩
  통과. `GetProcessHandleCount`로 센 핸들은 인자 2000번 · 결과 2000번 뒤 그대로, 받는 쪽 panic 500번씩 여섯 묶음에서도 고정. 복제
  핸들은 상속되지 않고, 열린 파일은 지울 수 없어(`error.PermissionDenied`) `all_closed` 검사가 유효하다
- [x] Windows `cli_test` 실패 둘(2026-12-23, 고침): `os.cmd` `pipe`(`CmdRelay`), `path.relative`, `cyber check` 중복 경로
- [x] N-176(2026-12-23, 고침): Windows의 `stdout_append` · `stderr_to_stdout`은 `CmdRelay`가 쓰고, `detach`와 함께면 `error.Unsupported`

## 2026-12-28 HANDOFF 정리 때 옮긴 항목

### 최근 끝낸 일 (2026-12-21 ~ 2026-12-28)

- N-175(2026-12-28): 빌림을 담은 리터럴을 바로 `switch`하거나 돌면(`switch V.r(&h.xs[0]):`,
  `for HP{s: h.xs.span()}.s |x|:`) 지역 변수에 담은 리터럴처럼 빌린 자리와 리스트 원소를 표시한다
  (`sema_alias.markLiteralBorrows`).
- N-174(2026-12-28): `scope` 호출이 인자의 옵션 · choice · result 안 리스트 원소를 빌려 주면 표시한다. 케이스는
  표시할 때 보고, 다른 케이스면 범위가 빈다(`sema_alias.caseFactor` · `uncheckedPath`). 구조체 깊이 제한은 16.
  벡터 · 맵은 N-240으로 남겼다.
- N-221(2026-12-28): 빌림을 거쳐 혼자 가진 리스트 버퍼를 해제하는 것(`p.* = {}`, 자리를 넘는 append, `clear`,
  `remove`)을 그 순간 표시와 견준다(`core.cy`의 `check_drop`). `show(&ys, &&xs[1])`과 맵 원소를 `if` 식으로 고른
  인자가 잡힌다. 반복문 · `switch`의 바깥 slice 표시는 참조에서 멈춘다(`markOuterSlices`의 `behindRef`). 평범한
  데이터 원소는 N-239로 남겼다. 결정은 `project_alias_exclusivity.md` 끝 절.
- N-181(2026-12-28): `hash`를 정의한 맵의 `m[k] op= v`가 키 사본을 흘리던 누수. `op=` 왼쪽의 시험 분석이 버려질 때
  그동안 낸 문장을 오버로드 후보처럼 되돌린다(`sema_func.Probe`). 12d265af 뒤로 `str` 키는 가려져 있었고 `[]int`
  필드 키로 재현된다. 결정은 `project_alias_exclusivity.md` 끝 절.
- N-225(2026-12-28): 공유 빌림을 든 값을 `scope` 인자로 넘긴 호출의 결과로 관리형 값을 쓰는 것을 막는다. 리터럴은
  부분마다, 그 밖의 값은 타입으로 본다(`sema_borrow.walkShared` · `sharedInType`). 빌린 값(`peek(&&p)`)도 타입으로
  보므로 공유 빌림 필드를 가진 구조체에서 `&T`를 돌려받아 쓰는 맞는 코드가 오류가 됐다(깨지는 변경, `&&T` 반환으로
  우회). 결정은 `project_alias_exclusivity.md` 끝 절. 리뷰의 미확인 의심: 클로저 · `Dyn` 등 `sharedInType`이 모르는
  타입은 공유로 본다(오탐 가능). 문법 변경이 없어 tars-agent · cyber.nvim에 옮길 것은 없다.
- 빌림의 열린 구멍 넷(2026-12-25, N-179 · N-180 · N-190 · N-222): `scope` 인자가 첫째가 아닌 호출의 공유 빌림 쓰기,
  지역 변수에 담은 `scope` 결과의 대상, 계산한 인덱스로 `^T` 원소를 빌려 준 `scope` 호출, 계산한 인덱스를 거친 안쪽
  원소 빌림. 결정은 `project_alias_exclusivity.md` 끝 절이다. 리뷰가 찾은 전부터 있던 것은 N-225(리터럴에 싼 `scope`
  인자)로 등록했고 N-223 행에 꼴 하나를 더했다. 사용자에게 보이는 문법 변경이 없어 tars-agent · cyber.nvim에 옮길 것은
  없다.
- 리터럴의 짝을 `key: value`로(2026-12-25, `project_colon_literals.md`): 맵과 구조체 모두 `P{x: 1}`이고 `P{x=1}`은
  파스 오류다. 저장소의 `.cy` · 문서 · tree-sitter · cyber.nvim을 함께 바꿨다. tars-agent는 안내와
  스파이크 의존을 `90807512`로 옮겼다. 다음 릴리스 때 의존을 태그로 옮긴다.
- URL 캐시(2026-12-24, N-201 ~ N-206): `~/.cyber/url`에 SHA-256 이름으로 두고 읽을 때 내용을 대조한다. loopback이 아닌
  `http://` import는 컴파일 오류다. 결정은 `project_flix_seven_questions.md`에 있다.
- 완성 순위 · 결정성 시험 · 오류 문구(2026-12-24, 위 문서의 2 ~ 4단계, N-207 · N-208): `cyber-lsp`가 `sortText`를
  보낸다. C API의 `CLItem`에 `origin`이 생겼다. verify가 17단계가 됐다. `//` · `/*`와 REPL의 다시 선언한 타입에 고치는
  법을 말한다. cyber.nvim에는 옮길 것이 없다(순서는 서버가 정한다). tars-agent의 프롬프트에 `//` 문구가 있으면 다음
  릴리스 때 고친다.
- 문서 · 소스 주석 · 오류 문구 다듬기(2026-12-24): 기준은 `docs/writing-guide.md`다. 찾은 버그는 등록부에
  적었고(N-179 ~ N-200) N-182 ~ N-185만 고쳤다.
- 로컬 VM 시험(2026-12-22 ~ 23, PR #15 merge): `task vm:test OS=ubuntu|fedora|windows`가 VMPal 골든 VM의 복제본에서 CI
  단계를 돌린다 (`src/tools/vm-test.sh`, `project_local_vm_test.md`). VMPal은 메인 PC에만 있고 원격 CI를 대신하지
  않는다. Ubuntu · Fedora arm64는 전부 통과했다. Fedora는 `-Dselinux`가 필요하고, arm64 Linux는 `test_lib.so`를 VM
  안에서 다시 빌드한다. Windows x64(Prism 에뮬레이션)도 2026-12-23에 전부 통과했다(7분 30초, 골든 VM에 `sh`용
  PortableGit).
- `File.@send`(2026-12-22, N-126): 핸들을 복제해 받는 스레드의 소유로 등록한다(`project_os_cmd.md`). 등록부의 N-126
  행은 `File`만 닫혔고 `Trap`은 열려 있다.
- study 문서 전체를 0.5.13 기준으로 다시 판정해 병합했다(2026-12-23). 새 항목은 N-140 ~ N-147이다.
- trait 객체의 borrow 검사(2026-12-23, N-43 · N-158 ~ N-160): `^Dyn[T]`에 부르는 모든 메서드가 객체를
  표시한다(`sema_alias.markTraitReceiver`). `&Dyn[T]` 인자도 표시한다. trait 객체의 borrow를 반환하는 `scope` 함수는
  컴파일 오류다.
- PR 14(LSP rename · 위치 색인 · signatureHelp)와 PR 16(study 문서 예제)을 리뷰하고 고쳐 merge했다(2026-12-23).
- N-142 · N-143(2026-12-23): 맵이 자리를 찾는 동안만 유효한 borrow 기록과, 취소 중 panic의 trace다. 내용은 등록부의
  행에 있다.
- Data 예제 2차(2026-12-26, 브랜치 `data-examples`): `text_diff.cy`(선형 공간 Myers) · `json_query.cy`(jq 부분집합,
  peg) · `csv_check.cy`(TOML 스키마) · `col_stats.cy`(describe · 히스토그램). 컴파일러와 런타임은 고치지 않고(언어 세션이
  따로 돌았다) 마찰만 모았다. 예제마다 Fable 리뷰를 받아 반영했다. 결정은 `project_data_examples.md`.
- Data 예제 셋(2026-12-22): `table_convert.cy` · `log_stats.cy` · `table_join.cy`. 이 예제들이 끌어낸 언어 고침은
  둘이다. choice `switch`가 여러 case를 받는다(`case .int, .float:`, 캡처는 payload 타입이 같을 때). 본문 없는 case가
  다른 타입의 캡처로 이어지던 구멍을 막았다(`sema_switch.CasePayloads`).
- N-124(2026-12-22): 프로그램 끝의 순환 panic이 spawn 스레드를 멈춘 뒤에 힙과 자원을 정리한다(`VM.checkCycles`).
- N-133 · N-134(2026-12-22): 제자리 호출(`R.xs << f()`)이 인자를 계산한 뒤에 자리를
  찾는다(`sema_move.finishGlobalTake`). 전역 변수를 선언의 역순으로 소멸하고, 소멸한 전역 변수를 쓰면
  panic한다(`vm.zCheckGlobal`). REPL의 힙 값 전역 변수는 세션 끝까지 산다(전에는 'Double free').
- 클로저 타입 오류 문구(2026-12-22): `Closure[F]`로 이름을 바꾸는 안은 검토 끝에 버렸다. `Func[F]`는 클로저 전용이
  아니라 함수 · 람다 · 클로저를 담는 union이기 때문이다(`fn` ⊂ `Func` ⊂ `OpaqueFunc`). 대신 클로저가 `fn(...)` ·
  `Func` 자리에 맞지 않을 때 캡처한 지역 변수의 이름과 쓸 타입을 오류에 붙인다(`sema_hint.funcValueHint`,
  `Chunk.last_closure`). 호출 · 템플릿 인자 · 대입 · 반환 · 필드 · 원소 · `as`에 적용했다. 테스트 9개를
  추가했다(`behavior_test.zig`에 등록해야 돈다). tars-agent · cyber.nvim 반영은 사용자가 취소했다. 다음 릴리스
  프롬프트를 갱신할 때 문구 변경만 참고한다.
- 2026-12-22 등록부 재판정: 열린 N 항목을 HEAD Debug로 다시 돌렸다. N-76 · N-78 · N-84는 이미 닫혀 있었고(갱신 누락),
  N-70은 재현되지 않았다. 그때 열린 것은 10개였다(6절 머리 현황). 큰 리터럴을 N-127, 산술 체인을 N-128로 등록했다. 둘
  다 일부가 닫혔고 남은 것은 행에 있다.
- N-101 · N-102(2026-12-22): `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 선언에서 컴파일
  오류다(`sema_type.requireValueType`).
- N-129 · N-130(2026-12-22): 함수 타입이 아닌 `Generator[int]` · `Func[int]`와 이름이 아닌 타입의 수신자를 문구 있는
  오류로 바꿨다. `fn (Ptr[Node])` 수신자가 동작한다.
- N-103 · N-131(2026-12-22): `never` 피연산자와 변환의 문구를 고쳤다. `if (c) panic('x') else 값`이 다른 가지의 타입을
  따른다. 세션에서 실패한 템플릿 확장이 다음 입력을 실패시키지 않는다(`compiler.dropFailedExpansions`).
- N-132(2026-12-22): `[]Any` · `Map[str, Shape]` · `^Shape`처럼 값이 없는 타입의 인자를 선언에서
  거부한다(`sema_type.requireHeldTypes` · `requirePointee`).
- N-57 · N-79 · N-64 · N-73(2026-12-22): 대입은 키 → 우변 → 자리 순서로 계산한다(`sema_assign.StorePlace`). `^T` 뒤
  리스트의 `|&x|` 캡처를 루프 밖 지역 변수에 담으면 컴파일 오류다(`sema_alias.noteLoopCapture`).
- N-61(2026-12-22): 관리형 원소 slice의 원소 borrow를 실행 시간 표에 적고 쓰기를 검사한다. 순회 대상이 계산한 인덱스
  아래에 있을 때도 바깥 slice를 표시한다(ac63d6e1). 남은 구멍은 등록부 '빌림의 열린 구멍' 절에 있다.
- 큰 리스트 · 맵 리터럴(65535바이트 넘음)은 힙 `[]T`로 만들고(N-127), 산술 체인은 sema와 MIR이 반복으로
  처리한다(N-128).
- `s.spawn`(scope 스레드) 1 · 2단계와 조상 취소 체인(N-122): `project_scope_spawn.md`
- N-120: `var x T = undef`(관리 타입)는 첫 대입 전까지 값이 없다. N-121: 버퍼를 할당할 때 길이도 함께
  써서, 할당 직후에 멈춰도 길이 없는 버퍼가 남지 않는다.
- 예제 `examples/tree_size.cy`(재귀 `s.spawn` 디렉터리 크기)
- N-123: `for xs |&&x|`를 파서가 색인 반복으로 푼다. 리스트 복사 캡처의 필드에 대입하면 컴파일 오류다.
- 0.6 배열 모듈 준비(2026-12-21): `==`가 마스크를 돌려주는 타입의 `!=`, `Range` 값으로 받는 `g[0..2, 1]` · `g[.., j]`,
  `Range.within`

### 성능 작업 (2026-12-28 끝남)

`docs/specs/2026-12-25-perf-next-plan.md`의 0 ~ 3단계를 마쳤다. 사용자가 2026-12-28에 할 일은 끝났다고 보았다.

- 끝난 것: std 기본 연산, 문자열 intrinsic, 참조 계수 쌍(루프 원소 사본 포함, `6deed4ee`), 할 일 없는 패스 건너뛰기,
  레지스터 배정, `memset`과 큰 객체 채우기 빼기(`019930c1`), builtin 본문 파싱 미루기(`1576f70e`)
- 하지 않기로 한 것: 파싱 · 바이트코드 캐시(`project_precompiled_bytecode.md`), 인라인 줄이기와 첫 호출 코드 생성
  (`project_lazy_codegen.md`), JIT 관문 다시 재기(계획 6절 끝)
- `1576f70e` · `da96ca74`와 이 정리는 아직 push하지 않았다

### 빌림 다음 할 일

마감 계획은 끝났고 N-58도 닫았다. 열린 구멍은 등록부의 '빌림의 열린 구멍' 절에 있다. 안전 쪽으로는 조건 인자의 안쪽
분기에서 나는 오탐이 남았다.

## 2026-12-29 HANDOFF 정리 때 옮긴 항목

HANDOFF의 2026-12-28 묶음 기록과 그 뒤 끝난 항목이다. 원문 그대로 옮긴다. 닫힌 N 항목의 상세는 등록부 6절의 각 행에 있다.

현재 브랜치(옛): `master`. 작업 트리는 깨끗하고 origin과 같다(2026-12-28 `b212367c`까지 push).

현재 상태(2026-12-28 묶음):
- 2026-12-28에 등록부의 버그를 차례로 고쳤다. 마지막 묶음 뒤 `task verify` 18단계가 통과했다.
  - 빌림: N-225(`scope` 인자의 공유 빌림), N-181(`hash` 맵 `op=` 키 누수), N-221(빌림을 거친 버퍼 해제, `core.cy`의
    `check_drop`), N-174(`scope` 호출의 옵션 · choice 안 원소), N-175(빌림을 담은 리터럴을 바로 `switch` · `for`,
    `sema_alias.markLiteralBorrows`), N-226(`str` 지역 변수 키의 맵 안 리스트 원소, `slicePath`의 `lentByCaller`)
  - 그 밖: N-191 · N-192(resolver 버퍼 길이, `math.mul32` · `clz32`의 32비트 변환), N-236(함수를 부르는 제자리 연산
    키를 한 번만 계산, `sema_assign.holdOperand`), N-214(오버로드 인자의 `if` 식 분기가 맞지 않으면 다음 후보,
    `sema_expr.semaExprNoCheck2`), N-189(함수의 `%S str` 같은 컴파일 시간 매개변수는 선언에서 컴파일 오류,
    `template.check_ct_param_type`), N-243(오버로드 인자인 `if` 식의 첫 분기를 정확 일치로, `Cstr.soft_exact`)
  - 리스트 · 맵 · `Set` · `Heap`이 키 · 원소의 `hash` · `==` · `@copy` · `@deinit`을 부르는 동안 fiber가 `suspend` ·
    `await`하면 panic한다(사용자 결정 둘, 깨지는 변경). `core.cy`의 `&&` 메서드마다 `#if type.runs_script(..)` 아래
    `@no_suspend_scope()`, `vm.c`의 `Fiber.no_suspend`. std의 대기는 그 안에서 스레드를 막는다. 이로써 N-238 · N-245와
    N-237의 맵 꼴이 닫혔다. 훅이 있는 원소 타입의 리스트 연산이 ReleaseSafe에서 op당 약 14 ns 느려졌다(가드가
    `append` → `reserve_own` → `move_grow`로 겹친다. 안쪽 메서드를 가드 없는 내부 구현으로 나누면 줄어든다).
  - N-246(리스트가 `@copy`만 있는 원소를 복제할 때 `@copy`를 부름, 복사는 필요한 만큼만, `core.cy` `PtrSpan.init` ·
    `init_lit`), N-237(자리를 나중에 찾는 호출의 취소 정리를 그 자리에서 다시 만듦, `sema_call.semaPlacePads` ·
    `semaOperandPads` · `clonePlace`. 전역 take의 through_call 경로는 N-249 때문에 취소로 실행해 보지 못했다)
  - 새로 등록: N-239 ~ N-249. 결정은 `docs/decisions/project_alias_exclusivity.md` 끝 절들, 사용자 영향은
    `docs/releases/unreleased.md`에 있다.

다음 에이전트에게(옛 첫 문단):
바로 시작하려면: 등록부 `docs/study/10-findings-register.md`에서 아래 "다음 할 일" 1 ~ 4의 후보 행을 읽고, 중요도와
고치기 난이도로 몇 건을 골라 사용자에게 순서를 보인 뒤 착수한다. 비교적 작은 후보는 N-244(N-243과 같은 자리),
N-193 · N-194, N-197 ~ N-200이다. N-237 계열의 N-247은 고쳤고(복제한 자리의 호출과 루프 반복 대상에 취소 정리),
N-248은 규칙대로의 동작으로 닫았다(원소 수신자의 자리는 인자 뒤, 사용자 결정). N-249는
고쳤다(문장 자신의 scope 표시를 쓰기 검사에서 뺀다, `own`). 전역 메서드 호출에서 값을 되돌리려 자리를 두 번째로
찾는 `@index_addr` 안의 suspend는 금지했다(사용자 결정). 표시 장치를 넓히는 빌림 구멍(N-227, N-239, N-241,
N-220)은 후속 구멍이 잘 나므로 사용자와 범위를 먼저 정한다.

다음 할 일 목록에서 지운 닫힌 항목: N-54(빌림의 열린 구멍), N-56 · N-221 · N-174 · N-175 · N-226 · N-179 · N-180 · N-225 ·
N-181(같은 절의 닫힌 내력), N-214 · N-263 · N-265 · N-266(맞는 프로그램이 거부됨), N-189 · N-190 · N-191 · N-192 · N-195 ·
N-196 · N-235(문서를 다듬다 찾은 버그), N-125(시작 안 된 `Thread`).

## 2027-01-01 HANDOFF 정리 때 옮긴 항목

"사용자 결정 대기"의 백엔드 서버 항목에 있던 DB 클라이언트 내력 원문:

- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈의 위치, netpoller 시기, DB
  순서
  - PostgreSQL · MySQL 클라이언트: `docs/specs/2026-12-31-sql-clients-plan.md`. 결정은 9절 끝(PG 먼저, wire 프로토콜,
    두 모듈, TLS는 스파이크 뒤). 0 · 1 · 2단계 끝(`hash.pbkdf2`, `postgres` 모듈, 트랜잭션 · 풀 · 취소, `project_postgres.md`). 풀은 먼저 들어온 `redis` 꼴(`pool.get()`, `FutureResolver` 깨우기)로 맞췄다. 3단계 TLS도 끝(`tls` 모듈, `sslmode`, `project_tls.md`). 리뷰 세 번(Fable 둘, 자동 보안 리뷰 둘)으로 Zig TLS 클라이언트 · 인증서 파서를 `src/std/zig_tls/`에 복사해 panic 경로와 체인 검사(CA · pathLen · EKU · 임계 확장)를 고쳤다(`e8a3dcbe`, `4a5e1ca4`). 남은 후보: `http`의 HTTPS도 이 사본으로 옮기기, `redis`의 `rediss://`(다른 PC 담당).
    4 · 5단계 MySQL도 끝(`mysql` 모듈, `project_mysql.md`): protocol 41, prepared statement의 바이너리 행을 MySQL 텍스트로,
    caching_sha2(전체 인증은 소켓이나 확인한 TLS에서만, `allow-unverified-password`), `ssl-mode`, `transaction` · 풀 ·
    `KILL QUERY`. MySQL이 TLS에서 클라이언트 인증서를 요청해 `zig_tls`에 CertificateRequest 받기를 더했다. push 뒤 자동
    보안 리뷰가 짚은 TLS 핸드셰이크 재시도 상한(64), PG `cancel`의 TLS, ParameterStatus 경계도 고쳤다. 공통 풀 모듈 `pool`도 끝(`project_pool.md`, `pool.Core[T]` 위에 세 모듈의 풀). 6단계 예제도 끝(`examples/tasks_api.cy`,
    PostgreSQL 위 JSON API, 마찰로 `pool.last_error()`가 돌아온 `Conn`의 문장 오류를 남김). `json.DecodeOptions`(엄격 · 모르는 멤버 거부)도 끝. 남은 후보: MySQL RSA 경로 · 메모리 상한 옵션.
    로컬 확인용 scratch mysqld(127.0.0.1:53306)는 세션 끝에 지웠다. Homebrew mysql@9.7은 root 비밀번호를 몰라 쓰지 않았다.
