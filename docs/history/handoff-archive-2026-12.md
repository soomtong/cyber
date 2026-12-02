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
