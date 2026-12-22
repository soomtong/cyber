# HANDOFF (2026-12-22): N-61 · 큰 리터럴 · 산술 체인 · 등록부 재판정 뒤

진행 중인 일과 다음 할 일만 적는다. 끝난 항목의 원문은 `docs/history/handoff-archive-2026-12.md`(맨 끝 절들이 2026-12-21에
옮긴 MIR · `s.spawn` · 열린 결함 정리 · Networking 절). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`,
결정은 `docs/decisions/INDEX.md`, 발견 이슈는 `docs/study/10-findings-register.md`(6절에 N-1 ~ N-134, 머리에 열린 항목 현황).

## 목표

Cyber fork를 Python · Perl · Shell 대체 스크립트 CLI로 다듬는다. 백엔드는 MIR을 거치는 바이트코드 VM 하나다(트리 경로는
2026-12-20에 지움).

## 현재 브랜치

`vmpal-local-vm-test`(PR https://github.com/soomtong/cyber/pull/15, 2026-12-22): VMPal 로컬 VM 시험. origin/master(0.5.13
릴리스 `adade453`)를 merge함. 아래는 master 기준 기록이다.

`master`, `5658c66e`(클로저 타입 오류 문구)까지 push함(2026-12-22, push는 지시 때만). 최근 릴리스 0.5.12(2026-12-19, 태그 `c6c4e671`,
`build-599-c6c4e67`, Latest, 기록은 `project_fork_release_ci.md` 끝). 그 뒤 master의 변경은 모두 `docs/releases/unreleased.md`에
있고 아직 릴리스 전이다. 다음 릴리스(0.5.13) 후보로 충분히 쌓였다.

## 현재 상태

- tars-agent `c9f22e0` push함(스펙 · TODO에 master 변경 기록, 프롬프트 반영은 다음 cyber 릴리스 때). cyber.nvim `0cf9a6c`
  (push 안 함): health 시험 실패는 Neovim 0.13의 비동기 `:checkhealth` 탓이었다. 빈 버퍼를 읽어 앞의 두 검사도 거저 통과했다.
  이제 filetype이 `checkhealth`가 될 때까지 기다린다
- 최근 끝낸 일(상세는 보관 파일과 결정 문서):
  - 로컬 VM 시험(2026-12-22, PR #15): `task vm:test OS=ubuntu|fedora|windows`가 VMPal 골든 VM의 복제본에서 CI 단계를 돈다
    (`src/tools/vm-test.sh`, `project_local_vm_test.md`). VMPal은 메인 PC에만 있고 원격 CI를 대신하지 않는다. Ubuntu · Fedora
    arm64는 전부 통과(Fedora는 `-Dselinux` 필요, arm64 Linux는 `test_lib.so`를 VM 안에서 다시 빌드). Windows는 이미지 다운로드가
    느려(78 ~ 260 KB/s) PR을 연 시점에 미확인
  - 클로저 타입 오류 문구(2026-12-22): `Closure[F]`로 이름을 바꾸는 안은 검토 끝에 버림. `Func[F]`는 클로저 전용이 아니라
    함수 · 람다 · 클로저를 담는 union이다(`fn` ⊂ `Func` ⊂ `OpaqueFunc`). 대신 클로저가 `fn(...)` · `Func` 자리에 맞지 않을 때
    캡처한 지역 이름과 쓸 타입을 오류에 붙인다(`sema_hint.funcValueHint`, `Chunk.last_closure`). 호출 · 템플릿 인자 · 대입 ·
    반환 · 필드 · 원소 · `as`에 적용. 테스트 9개 추가(`behavior_test.zig`에 등록해야 돈다). tars-agent · cyber.nvim 반영은
    사용자가 취소함(다음 릴리스 프롬프트 갱신 때 문구 변경만 참고)
  - 2026-12-22 등록부 재판정: 열린 N 항목을 HEAD Debug로 다시 돌림. N-76 · N-78 · N-84는 이미 닫혀 있었고(갱신 누락), N-70은
    재현 안 됨. 열린 것은 10개(6절 머리 현황). 큰 리터럴을 N-127, 산술 체인을 N-128로 등록(둘 다 닫힘, 남은 것은 행에)
  - N-101 · N-102(2026-12-22): `Dyn[T]` · `Any` · trait을 값 자리에 쓰면 선언에서 컴파일 오류(`sema_type.requireValueType`)
  - N-129 · N-130(2026-12-22): 함수 타입이 아닌 `Generator[int]` · `Func[int]`, 이름이 아닌 타입의 수신자를 문구 있는 오류로. `fn (Ptr[Node])` 수신자가 동작
  - N-103 · N-131(2026-12-22): `never` 피연산자 · 변환의 문구, `if (c) panic('x') else 값`이 다른 가지의 타입을 따름, 세션에서
    실패한 템플릿 확장이 다음 입력을 실패시키지 않음(`compiler.dropFailedExpansions`)
  - N-132(2026-12-22): `[]Any` · `Map[str, Shape]` · `^Shape`처럼 값이 없는 타입의 인자를 선언에서 거부(`sema_type.requireHeldTypes` · `requirePointee`)
  - N-57 · N-79 · N-64 · N-73(2026-12-22): 대입은 키 → 우변 → 자리 순서(`sema_assign.StorePlace`), `^T` 뒤 리스트의 `|&x|` 캡처를
    루프 밖 지역에 담으면 컴파일 오류(`sema_alias.noteLoopCapture`)
  - N-61(2026-12-22): 관리형 원소 슬라이스의 원소 빌림을 실행 시간 표에 적고 쓰기를 검사. 계산 인덱스 아래 순회 대상도
    바깥 슬라이스를 표시(ac63d6e1). 남은 구멍은 `project_alias_exclusivity.md` 끝 절 '남은 것'
  - 큰 리스트 · 맵 리터럴(65535바이트 넘음)은 힙 `[]T`로(N-127), 산술 체인은 sema · MIR 반복으로(N-128)
  - `s.spawn`(scope 스레드) 1 · 2단계와 조상 취소 체인(N-122): `project_scope_spawn.md`
  - N-120 `var x T = undef`(관리 타입)는 첫 대입 전까지 값 없음, N-121 버퍼 길이와 정지
  - 예제 `examples/tree_size.cy`(재귀 `s.spawn` 디렉터리 크기)
  - N-123 `for xs |&&x|`(파서가 색인 반복으로 풀기), 리스트 복사 캡처의 필드 대입은 컴파일 오류
  - 0.6 배열 모듈 준비(2026-12-21): 마스크 `==` 타입의 `!=`, `g[0..2, 1]` · `g[.., j]`를 `Range` 값으로, `Range.within`

## 다음 할 일

- [ ] 사용자 결정 대기 항목(아래 절) 중 다음 예제 범주.
- [x] CI Windows(gnu · msvc) Debug 실패: master `adade453`의 Latest Build(run 51002985726)에서 Windows gnu · msvc 모두 통과.
  같은 run의 arm64 macOS job은 태그 push의 `concurrency: latest`로 취소됨(실패 아님)
- 0.5.13은 다른 PC에서 릴리스됨(`adade453`, 태그 run 51007356725). 릴리스 기록 확인은 그쪽 세션 몫
- [ ] PR #15: Windows 골든 VM(`task vm:setup OS=windows`)과 `task vm:test OS=windows` 결과를 PR에 덧붙이고 리뷰 · merge
- [ ] `s.spawn` 남은 한계(`project_scope_spawn.md` N-122 절): 대기 없이 `resume`만 도는 수동 fiber 안의 scope는 취소 뒤에도
  블록 뒤 코드가 돈다. 취소 중 `@deinit`이 그 전에 띄운 스레드를 `await`하면 panic(의도, 문서화)
- [ ] N-123 남은 한계: 람다 안의 복사 캡처 필드 쓰기, `&&self` 메서드 호출, 명시 빌림(`p := &&d`)은 검사하지 않음. 같은
  receiver의 다른 필드에 독점 빌림을 겹치지 못함(기존 빌림 검사기의 필드 구분 한계). LSP hover · goto · highlight ·
  rename은 `|&&x|`에서 원본 위치로 맞다(`src/lsp/test.zig` 시험 추가)
- [ ] MIR 2단계 잔여(작음): 인라인 몸체 안 호출의 인자 칸 배치, 컴파일 시간(`setSiteLayout` · `Type.size` · 합치기), `bc_emit.zig`의
  트리 시절 구조(`GenValue`, `Proc`당 `Block`, `bc_local_map`). 3단계(데이터 흐름, 이동 · drop 정리)는 계획
  `docs/specs/2026-12-14-mid-ir-plan.md` 4절, 시작 전 7절 2 · 3을 사용자에게 묻는다
- [ ] 열린 N 항목(등록부 6절 현황): 메모리 안전 N-124 · N-126 · N-134, 평가 순서 N-80 · N-81 · N-133, cancel 누수
  N-65 · N-69 · N-71, 누수 N-83 · N-125
- [ ] 후보(미재현, N-100 리뷰): `callFunc`가 `ensureTotalStackCapacity` → `growStackPrecise`를 부르면 pc가 `unreachable`에 닿을 수 있음

## 사용자 결정 대기

- [ ] Networking 다음 예제 범주(Networking 끝). 다음 할 일. 제안은 Text 또는 Data(CSV · JSON 변환, 로그 집계)
- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈 위치, netpoller 시기, DB 순서
- [ ] `project_os_files.md` 끝 "예제가 드러낸 다음 후보"의 남은 것: 바이트 크기 포매터, `main` 오류 trace 위치, wasi의 `os`
  (지원 대상에서 빼고 컴파일 오류로 막는 안을 제안함), `Result.is_ok()` · `is_error()`
- [ ] numpy 같은 배열 모듈: 언어 준비는 2026-12-21 끝(`!=` 메서드, 사용자 타입의 섞인 범위 인덱스, 비교 검토
  `project_std_ndarray_survey.md`). 용도 · 차원 · BLAS · 모듈 이름과 `Range` step은 사용자가 0.6 이후로 미뤘다. `random`의
  가중치 선택 · 비복원 추출도 그때
- [ ] tars-agent: 능력 결과를 닫힌 error set으로 할지(그쪽 `docs/TODO.md` 60행)
- [ ] effect 시스템 R 채널: 지금은 서비스 trait + `Env` struct 관용구(A안). 암시적 context 파라미터(B안)는 설계 문서 없음

## 다음 에이전트에게

빌림 마감은 끝났다. 시험 케이스 기대값은 `/private/tmp/claude-501/n53/gen.py <case>...`로 만들었다(없으면 `cyber`의 stderr를
`--cytest: panic|error` 꼴로 옮긴다). 전수 비교는 `git worktree add`로 기준 커밋을 따로 빌드하고 `xargs -P 6`으로
`cyber compile`을 돌린다. 구현마다 Fable 리뷰, 문서 반영, 커밋. Fable 리뷰는 `git archive <커밋>`으로 따로 빌드하게 해야
작업 트리 수정과 섞이지 않는다.

- `core.cy` 줄이 밀리면 시험의 `core:N`을 `python3 src/tools/remap_core_lines.py`로 한 번 갱신한다(두 번 돌리면 두 번 밀림)
- spawn을 쓰는 시험은 wasm에서 'unsupported'라 `behavior_test.zig`의 스레드 묶음(`scope_spawn.cy` 근처)에 등록한다
- `task verify`는 약 50분. 도는 동안 src를 고치지 않고, rc를 확인한 뒤에만 커밋한다
- Zig `Thread` 구조체에 필드를 더하면 ZThread 패딩 compileError가 난다(VM 쪽 상태는 큐 · 상태 구조체에 둔다)

## 열린 구멍 · 작은 할 일

- 빌림: 제네릭 함수의 빌림(`project_borrow_model.md`). 지역에 담은 빌림의 실행 시간 표시는 N-1로 끝.
- partial vector `==`는 막혀 있다(문서화). 넣는다면 `.vector`처럼 통째 비교가 아니라 길이와 원소별 비교(초기화 안 된 꼬리).
  `print([3]C)`가 `@copy` 있는 원소를 15번 복사한다(`to_print_string` 복사 경로의 특성, `dump`는 3번).
- F-225: infer 자리만 다른 제네릭 오버로드가 같은 시그니처 오류, `AsSpan[%T]` 추론 없음. 고치면 `random.choice` · `shuffle`에
  `Array` · `[N]T` 판.
- `Span`의 빌림 순회(`for v[..] |&e|`)가 없다('`[&]int` can not be iterated by borrow.'). 지금은 `&v[i]`. `|&&e|`는 span도 받는다.
- 컴파일 타임 `#for` 순회는 `switch` 안에서만.
- error set 남은 한계: `project_error_sets.md`.
- `Dir.walk`: F-258(aarch64 linux `O_DIRECTORY`), 정렬 · 깊이 제한 · `skip_dir` 없음, Windows 미실행.
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 빠진 절이 스물 남짓(동작 영향 없음).
- agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서 거부된다. 세션 겸용으로 바꿀지 볼 만하다.
- `parse_args`: `-min 3`(띄어 쓴 값)은 `min`이 빈 값, 사용법(usage) 생성 없음, 종료 코드 2 경로는 behavior 시험 밖.
- 작은 것: `xs == {}` 오류 문구, `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만, `?.` 뒤 LSP 완성
  미확인, `Duration.truncate` 없음.
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 Windows 실행 확인.
- 다시 걸리면 볼 마찰(결정 대기 아님): 제너레이터 안 `for` 너머 `yield`, 제너레이터를 슬라이스로 모으기, 슬라이스 `map`,
  튜플 분해, 두 갈래가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).

## 0.5.11 리뷰가 남긴 것 (다음 패치 후보)

- 한도 아래 리터럴에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables'(큰 리터럴은 2026-12-22에 풀었다, N-127,
  `project_compiler_limits.md` 끝 절)
- N-124 `procOp`의 raw `*CmdProc`(N-60의 `Process` 판, 코드 읽기), N-125 시작 안 된 `Thread` 누수, N-126 `@send`가 만든 자원의
  소유(`File` · `Trap`에 owner를 옮기는 `@send`)
- 과부하에서 `http.get`이 가끔 `error.Unknown`(재현 불안정, `waitConnected`의 errno 매핑 의심)
- Linux `connectIp`의 `SOCK_CLOEXEC` 원자성
- O-21 `memsetz`가 작은 구조체 생성을 ~40% 느리게(빈칸만 지우기), cte의 `=> return`이 'Unsupported'
- 산술 체인은 2026-12-22에 풀었다(N-128, `project_compiler_limits.md` 끝 절). 남은 것: `str` `+` · 연산자 메서드 체인의 단마다 숨은 지역(약
  250항, 위 리터럴 항목과 같은 뿌리), `and` · `or` 체인은 여전히 단마다 중첩 한 단, `const X = Y + Y + ...` 초기값은 cte가
  재귀해 Debug 16 MiB worker에서 800항쯤부터 크래시(전부터, 파서 한도만 받음)
- `switch` 안 `#for 0..2 |i|:`가 설명 없는 'CompileError: Unsupported'(범위 위치, N-63 리뷰가 만남)
- N-61 뒤처리: 원소 빌림을 담는 지역 표시가 반복당 약 25 ns. `@borrow_push`의 `what`을 panic 때만 만들거나 한 문장의 표시를
  묶어 줄일 수 있다. 커밋 전 `task verify`를 아직 돌리지 않았다
- 인덱스 루프 N-46 오탐을 sema 기록(주인에 대한 `&&` · 대입 · 이동)으로 판정하는 방식

## 빌림 다음 할 일

마감 계획은 끝났고 N-58도 닫았다. 남은 빌림 항목은 등록부 N-56(`[]T` 사본 버퍼 공유, N-61의 실행 시간 표시로 대부분 닫음. 남은 구멍은 `project_alias_exclusivity.md` 끝 절 '남은 것': 호출 결과 슬라이스 쓰기, 안쪽 블록 대입, `scope` 반환 등) · N-57(닫음, 참조 목록 빌림 순회 뒤
다른 참조로 변경), N-54의 `getRef()[0] = v`, 조건 인자 안쪽 갈래 오탐.

## 성능 점검 남은 것

결정 `docs/decisions/project_startup_compile_cost.md`. `use os` + `print(1)` 17.8 → 8.6 ms까지 왔다.

- [ ] core · std 파싱 캐시, `semaCancelPad` · `ct_inline.evalStmts`
- [ ] 벤치에 시작 비용과 새 기능(`Map` · `json` · `regex` · `spawn`) 추가

## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통 구멍 13개를 더 찾았다(N-42). 지역
  흐름이 너무 많아(갈래 값, `?else` 기본값, 빌림의 빌림, `?&T(x)` 변환, 다중 대입, 벡터 원소) 꼴 대조로는 닫히지 않는다.
- trait 호출 대상을 실행 시간에 표시: 대상 타입 · 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 못 만든다.
  VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관 시 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부해 하지 않았다(N-43에 남김).
- 시험 함수 안 지역 이름을 main 지역과 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는 이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 씀).

## 핵심 파일

- 실행 시간 표시: `src/sema_alias.zig` `anchorOf` · `findAnchor` · `cloneAnchor`(참조 수신자 원소), `keptPlaces`(갈래 값 되돌아가기,
  `readsGoneLocal`), `holdPending`(`_multi` 되짚기), `markLoopBranches`, `noteBranchValue`(`alias_global_created`), `holdsMark`
- 빌림 검사기: `src/sema_borrow.zig` `checkLoopOwners` · `checkLoopOwner` · `loopKeepsHeldBorrow` · `followedByBreak`,
  `addFieldBorrowLoan`(주인 없는 빌림, `out.p = &G` 오류), `placeThroughShared`(호출 결과 span)
- 쓰기 검사: `src/sema_assign.zig` `semaAssignToIndexStmt`의 `@set_index` 갈래, lambda 캡처: `src/sema_local.zig` `captureParentLocal`
- 문서: `docs/decisions/project_alias_exclusivity.md` "마감 판정" 절과 세션 3 항목, `project_borrow_model.md` N-46 절,
  `docs/study/10-findings-register.md` 6절 N-52 ~ N-58
