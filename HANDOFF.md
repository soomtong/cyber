# HANDOFF (2026-12-13): 빌림 마감 계획 끝(세션 3, N-52 ~ N-55 · `prev` · `break` 완화 · 스펙 확정), 다음은 사용자 결정 대기 목록

진행 중인 일과 다음 할 일만 적는다. 끝난 항목의 원문은 `docs/history/handoff-archive-2026-12.md`(맨 끝 절이 2026-12-13에 옮긴
0.5.10 뒤 API 빈틈 ~ N-16). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`, 결정은
`docs/decisions/INDEX.md`, 발견 이슈는 `docs/study/10-findings-register.md`(6절에 N-1 ~ N-44).

## 목표

Cyber fork를 Python · Perl · Shell 대체 스크립트 CLI로 다듬는다. 지금 흐름은 findings 등록부의 열린 결함(주로 빌림 ·
배타성 건전성 구멍)을 하나씩 닫는 것. 사용자 결정(2026-12-13)의 빌림 마감 계획(세 세션)은 세션 3으로 끝났다. 남은 빌림
구멍은 등록부와 `docs.md`에 한계로 확정했다. 다음 흐름은 "사용자 결정 대기"에서 고른다.

## 현재 브랜치

`master`. origin보다 많이 앞서 있다(0.5.10 뒤 모든 커밋). push는 지시 때만. 마지막 코드 커밋 `202b4af2`(세션 3 리뷰 반영). 작업 트리 깨끗.

## 현재 상태

- 최근 릴리스 0.5.10(2026-12-06, 태그 `c2e4dbd0`, `build-286-c2e4dbd`). 노트 `docs/releases/0.5.10.md`. 그 뒤 변경은 `docs/releases/unreleased.md`에 커밋 순으로 쌓인다.
- master는 origin보다 앞서 있다: 0.5.10 뒤 성능 커밋(`98a76dea` 닿을 때만 본문 검사, `ebbcc283` extern 트램펄린 등)과
  `c94b6ba7`(CLAUDE.md · 결정 색인), `23dd6bb9`(site checker), `dcfac3b4`(ip country), `fb252be2`. push는 지시 때만.
- 0.5.10 뒤 std 묶음: `559570a3`(Io를 만들 때 environ을 훑음: `unset_env` 뒤 `os.cmd` abort 고침),
  `4a6f737a`(파일 마지막 doc 주석), `365b504a`(1순위 묶음), `d96745d6`(environ 고침을 libc · 비-wasi로 한정: wasm 빌드가
  깨졌었다), `d3a80909`(2순위의 csv · binary · compress와 두 고침). 마지막 전체 verify는 `202b4af2`(2026-12-13 세션 3 끝, 16단계 모두 rc=0).
- 다른 저장소: cyber.nvim `08d3721`(`[&const]T` 문법 동기화, push 안 함), tars-agent `5dd118d`(TODO에 cyber 변경 반영 항목들,
  push 안 함). 작업 트리 깨끗.

## 완료된 작업 (2026-12-13 여섯 번째 세션 = 마감 계획 세션 3, 빌림 마감 끝)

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

## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). 지역
  흐름이 너무 많아(갈래 값, `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소) 꼴 대조로는 닫히지 않는다.
- trait 호출 대상을 실행 시간에 표시: 대상 타입 · 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 못 만든다.
  VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관 시 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부해 하지 않았다(N-43에 남김).
- 시험 함수 안 지역 이름을 main 지역과 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는 이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 씀).

## 빌림 다음 할 일

마감 계획(세 세션)은 끝났다. 남은 빌림 항목은 등록부 N-56 ~ N-58과 위 "열린 채 남긴 것". 사용자 결정 없이 고를 만한 것은
N-58(컴파일러 panic, 다중 대입의 `parent_local` 정리)이다.

- [ ] 저장소 `.cy` 전수 비교(세션 시작 `332715c5` 대 HEAD)는 이번 세션에 돌리지 못했다. 다음에 한 번 돌린다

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

## 지금 하던 일: karan Networking 범주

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
- 남은 한계(`project_net.md`): `connect`가 숫자 주소에도 `getaddrinfo`, `os.parse_args`가 모르는 옵션을 `rest`에 넣음,
  `f(?T)` · `f(T)` 겹쳐 싣기에 상수는 모호, send 도중 panic 누수, 세 레코드 넘는 상호 재귀 send, Listener RST 경쟁,
  fiber와 소켓 연동(이벤트 루프) 없음, `if` 식의 옵션 캡처 없음

## 성능 점검 남은 것

결정 `docs/decisions/project_startup_compile_cost.md`. `use os` + `print(1)` 17.8 → 8.6 ms까지 왔다.

- [ ] core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`
- [ ] 벤치에 시작 비용과 새 기능(`Map` · `json` · `regex` · `spawn`) 추가

## 사용자 결정 대기

- [ ] Networking 다음 예제 범주(Networking 끝)
- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈 위치, netpoller 시기, DB 순서
- [ ] `project_os_files.md` 끝 "예제가 드러낸 다음 후보": `!else` void 블록, `Walker.skip`, chmod · symlink · `link_info`,
  바이트 크기 포매터, `parse_args` `--`, `main` 오류 trace, `Wyhash.update` 속도, wasi의 `os`
- [ ] `project_enum_from_name.md` 끝 std 후보: `first()` · `get(i)`, enum 값의 `name()`, `count(pred)`(`split_once` · `strip_prefix`는 끝)
- [ ] numpy 같은 배열 모듈(0.6 후보): `project_std_ndarray_todo.md`의 "정할 것"을 먼저 묻는다. `random`의 가중치 선택 · 비복원 추출도 그때
- [ ] tars-agent: 능력 결과를 닫힌 error set으로 할지(그쪽 `docs/TODO.md` 60행)
- [ ] effect 시스템 R 채널: 지금은 서비스 trait + `Env` struct 관용구(A안). 암시적 context 파라미터(B안)는 설계 문서 없음

## 열린 구멍 · 작은 할 일

- 빌림: 제네릭 함수의 빌림(`project_borrow_model.md`). 지역에 담은 빌림의 실행 시간 표시는 N-1로 끝.
- `Span`의 빌림 순회(`for v[..] |&e|`)가 없다. 지금은 `&v[i]`.
- F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판.
- 컴파일 타임 `#for` 순회는 `switch` 안에서만.
- error set 남은 한계: `project_error_sets.md`.
- `Dir.walk`: F-258(aarch64 linux `O_DIRECTORY`), 정렬 · 깊이 제한 · `skip_dir` 없음, Windows 미실행.
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 빠진 절이 스물 남짓(동작 영향 없음).
- agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서 거부된다. 세션 겸용으로 바꿀지 볼 만하다.
- 작은 것: `xs == {}` 오류 문구, `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만, `?.` 뒤 LSP 완성
  미확인, `Duration.truncate` 없음.
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 Windows 실행 확인.
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터 안 `for` 너머 `yield`, 제너레이터를 슬라이스로 모으기, 슬라이스 `map`,
  튜플 분해, 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).
