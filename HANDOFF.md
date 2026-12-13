# HANDOFF (2026-12-13): 빌림 건전성 마감 계획, 세션 2 끝(N-47 ~ N-51), 다음은 세션 3(N-52 · N-53 + 남은 세션 2 항목 + 스펙 확정)

진행 중인 일과 다음 할 일만 적는다. 끝난 항목의 원문은 `docs/history/handoff-archive-2026-12.md`(맨 끝 절이 2026-12-13에 옮긴
0.5.10 뒤 API 빈틈 ~ N-16). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`, 결정은
`docs/decisions/INDEX.md`, 발견 이슈는 `docs/study/10-findings-register.md`(6절에 N-1 ~ N-44).

## 목표

Cyber fork를 Python · Perl · Shell 대체 스크립트 CLI로 다듬는다. 지금 흐름은 findings 등록부의 열린 결함(주로 빌림 ·
배타성 건전성 구멍)을 하나씩 닫는 것. 사용자 결정(2026-12-13): 아래 "마감 계획"대로 세 세션 안에 빌림 버그 수정과 스펙
확정을 끝낸다. 묻지 않고 계획 순서대로 진행한다.

## 현재 브랜치

`master`. origin보다 많이 앞서 있다(0.5.10 뒤 모든 커밋). push는 지시 때만. 마지막 코드 커밋 `332715c5`(세션 2). 작업 트리 깨끗.

## 현재 상태

- 최근 릴리스 0.5.10(2026-12-06, 태그 `c2e4dbd0`, `build-286-c2e4dbd`). 노트 `docs/releases/0.5.10.md`. 그 뒤 변경은 `docs/releases/unreleased.md`에 커밋 순으로 쌓인다.
- master는 origin보다 앞서 있다: 0.5.10 뒤 성능 커밋(`98a76dea` 닿을 때만 본문 검사, `ebbcc283` extern 트램펄린 등)과
  `c94b6ba7`(CLAUDE.md · 결정 색인), `23dd6bb9`(site checker), `dcfac3b4`(ip country), `fb252be2`. push는 지시 때만.
- 0.5.10 뒤 std 묶음: `559570a3`(Io를 만들 때 environ을 훑음: `unset_env` 뒤 `os.cmd` abort 고침),
  `4a6f737a`(파일 마지막 doc 주석), `365b504a`(1순위 묶음), `d96745d6`(environ 고침을 libc · 비-wasi로 한정: wasm 빌드가
  깨졌었다), `d3a80909`(2순위의 csv · binary · compress와 두 고침). 마지막 전체 verify는 `e1d3da6d`(16단계 모두 rc=0).
- 다른 저장소: cyber.nvim `08d3721`(`[&const]T` 문법 동기화, push 안 함), tars-agent `7d84d87`(TODO에 cyber 변경 반영 항목들,
  push 안 함). 작업 트리 깨끗.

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


## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). 지역
  흐름이 너무 많아(갈래 값, `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소) 꼴 대조로는 닫히지 않는다.
- trait 호출 대상을 실행 시간에 표시: 대상 타입 · 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 못 만든다.
  VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관 시 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부해 하지 않았다(N-43에 남김).
- 시험 함수 안 지역 이름을 main 지역과 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는 이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 씀).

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

## 핵심 파일

- `src/sema_alias.zig:1860` `checkReturnHops`, `:1930` `deepRef`, `:1999` `deepPlace`, `:1774` `isDeepLocal`: callee 쪽 검사
- `src/sema_alias.zig:777` `scopeReceiver`(`call_trait` 갈래), `:140` `traitCallUnder`, `:873` `reportUnheldRef`, `:1601`
  `collectPlaces`, `:1740` `dropHolds`(`alias_deep_locals` 정리)
- `src/sema_borrow.zig:74` `checkReturnOwners`: 재설계 때 깊은 비트를 볼 자리(끝에서 `checkReturnHops` 호출)
- `src/sema_stmt.zig:496` `deep_iter`, `:548` 캡처를 `noteDeepCapture`로 적는 곳
- `src/chunk.zig` `alias_deep_locals`, `src/ir.zig` `CallTrait.scope_idx`
- `docs/decisions/project_alias_exclusivity.md` 끝 절, `docs/study/10-findings-register.md` 6절 N-42 ~ N-44 행
- 세션 2에서 더한 것: `sema_borrow.zig` `borrowsIntoGlobalBufferByLocal` · `globalBufferRoot` · `borrowsGlobalPlace` ·
  `borrowsIntoUnmarkedBranch`, `sema_alias.zig` `markLoopBranches` · `readsBranchResult` · `markLoopGlobalCall` · `keptAnchor` ·
  `unmarkedGlobalBranch`, `chunk.zig` `global_place_res` · `global_unmarked_res`, `sema_stmt.zig` `for` 머리(`mark_global`)
- 리뷰 재현: 위 "완료된 작업"의 `review_s2/` · `review_s3/`

## 다음 에이전트에게

세션 2는 끝났다. "마감 계획"의 세션 3 항목을 위에서부터 묻지 않고 진행한다. 전수 비교는 `git worktree add`로 HEAD를 따로 빌드하고 `xargs -P 6`으로 `cyber compile`을 돌린다(쌍마다 약
10분). 구현마다 Fable 리뷰, 문서 반영, 커밋.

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
