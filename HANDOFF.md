# HANDOFF (2026-12-25): 0.5.16 릴리스 뒤, VM 최적화

진행 중인 일과 다음 할 일만 적는다. 그 밖의 내용은 다음 문서에 있다.

- 끝난 항목의 원문: `docs/history/handoff-archive-2026-12.md`(맨 끝 절들이 2026-12-21에 옮긴 MIR · `s.spawn` · 열린 결함
  정리 · Networking과 2026-12-24에 옮긴 0.5.15 항목)
- 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정: `docs/dev-notes.md`
- 결정: `docs/decisions/INDEX.md`
- 발견 이슈: `docs/study/10-findings-register.md`(6절에 N-1 ~ N-224, 머리에 열린 항목 현황)

## 목표

Cyber fork를 Python · Perl · Shell을 대신하는 스크립트 CLI로 다듬는다. 백엔드는 MIR을 거치는 바이트코드 VM 하나다. 트리
경로는 2026-12-20에 지웠다.

## 현재 브랜치

`master`. 문서 사이트 개편(`docs-site-upgrade`)을 2026-12-24에 fast-forward로 병합해 push했고(`361578a7`), Gen Docs가
배포했다. 릴리스 run이 도는 동안에는 master push가 그 run을 취소하므로(`concurrency: latest`)
릴리스가 끝난 뒤에 push한다. 최근 릴리스는 0.5.16이다(2026-12-24, 태그 `14595a39`, `build-800-14595a3`, Latest,
Homebrew `soomtong/tap/cyber`). 기록은
`project_fork_release_ci.md` 끝에 있다. 그 뒤 변경은 `docs/releases/unreleased.md`에 모은다. push는 지시가 있을 때만
한다.

## 현재 상태

- 에이전트 스킬(2026-12-23): 1~7단계가 끝났다. 브랜치 `worktree-agent-skills-plan`에서 작업해 master에 fast-forward로
  병합했다. 남은 일은 아래 "다음 할 일"의 첫 항목에 있다. 계획과 단계별 기록은 `docs/decisions/project_agent_skill.md`에
  있다.
- tars-agent는 0.5.16으로 올려 push했다(`a310628`, 안내의 오류 표 · 스파이크 · 명세, s1 56개 통과). cyber.nvim은
  `min_lsp_version`을 0.5.16으로 올려 push했다(`ac0f525`, 2026-12-24).
- 최근 끝낸 일(상세는 보관 파일과 결정 문서):
  - 2026-12-28 오후: 중요도와 난이도로 고른 네 건을 고쳤다. N-191 · N-192(resolver 버퍼 길이, `math.mul32` · `clz32`의
    32비트 변환), N-236(함수를 부르는 제자리 연산 키를 한 번만 계산, `sema_assign.holdOperand`), N-226(`str` 지역 변수
    키의 맵 안 리스트 원소 표시, `slicePath`의 `lentByCaller`. 분기 안의 빌림은 N-220 때문에 건너뛴다), N-214(오버로드
    인자의 `if` 식 분기가 맞지 않으면 다음 후보, `sema_expr.semaExprNoCheck2`). 새로 등록한 것은 N-242.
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

## 다음 할 일

최적화(JIT 앞의 VM 1 ~ 3단계)가 만든 것으로 알려진 버그는 남아 있지 않다. 최적화를 리뷰하다가 찾은 N-211 ~ N-224는 모두
전부터 있던 것이고, 사용자가 2026-12-25에 남은 것을 다음 세션으로 넘겼다. 다음 순서로 본다.

1. 해제된 메모리를 읽는 것: 등록부 '빌림의 열린 구멍' 절의 남은 항목들(N-227, N-54, N-239, N-240, N-241,
   N-242). N-56은 2026-12-26에, N-221 · N-174 · N-175 · N-226은 2026-12-28에 닫았다. 빌림 표시 장치를 넓히는
   고침은 리뷰마다 후속 구멍이 나왔다. 사용자가 2026-12-28에 "고치는 것보다 생기는 이슈가 많다"며 중요도와 난이도로
   골라 착수하라고 했다. 남은 것은 대부분 표시 장치를 넓히거나 설계가 부딪치는 것이다(N-227, N-239, N-241, N-220).
2. 조용히 틀리는 것: N-223(평가 순서).
3. 맞는 프로그램이 panic하거나 거부되는 것: N-220. N-214는 2026-12-28에 닫았다.
4. 오류 문구와 세션: N-209(타입 오류 대신 'Internal error'), N-210(다시 선언한 타입이 실패하면 앞 타입이 사라짐).

- [ ] 도메인 예제. 17개는 PR 20으로, 6개와 매뉴얼의 "Structuring a script" 절은 PR 22로 병합했다
  (2026-12-26). 남은 것: 표에 남은 helper(std에 생기면), 정하지 않은 후보 셋(`tree_size` · `inverted_index` · `coin_flip`),
  마찰 목록(const의 newtype과 choice 전송은 PR 21로 고쳤다). `docs/decisions/project_domain_examples.md`에 있다.
- [ ] 문서 사이트 개편의 마무리. 배포는 끝났다(2026-12-24). 내용은 `docs/decisions/project_docs_site.md`에 있다. 로컬에서
  `task docs:site`(wasm이 있으면 playground · tour 포함) 뒤 `task docs:serve`로 본다. master를 push하면
  `gen-docs.yml`이 tour를 검사하고 배포한다. 남은 것: README의 Homepage · Playground 링크(지금은
  upstream 주소), tour 수업을 더 늘릴지(스레드 · fiber는 wasm 빌드에 없어 뺐다). `docs.md`나 `tour.md`를 고치면
  `task docs:check` · `task tour:check`를 돌린다.
  두 검사는 아직 `task verify`와 PR CI에 들어 있지 않다(tour 검사만 배포 workflow에 있다). 넣을지 정한다.
- [ ] 에이전트 스킬 마무리. 1~7단계는 브랜치 `worktree-agent-skills-plan`에서 끝내고 master에 병합했다. 남은 일은
  master에서 해도 된다.
  - 끝난 것: `cyber check`(`src/check_cli.zig`), 안내의 "Write this, not that"과 인용 오류 검사, 파서의 외래 키워드 ·
    `->` 누락 · `!else |e| 값` · `cyber -e` 힌트, `cyber doc --skill [dir]`(`src/doc_cli.zig` `exportSkill` · `skillMd`,
    머리 `docs/agent-skill.md`, 저장소 사본 `skills/cyber-lang/SKILL.md`), 레시피 11개(`docs/agent-recipes.md`, cli
    테스트가 실행), 메서드 목록 컴파일 · 모듈 대조 cli 테스트, README "With a coding agent" 절, `install.sh` 끝 안내 한
    줄
  - 결정 3의 스킬 범위는 작성만으로 정했다(컴파일러 작업 제외, 2026-12-23). 먼저 사용자에게 물을 것은
    `project_agent_skill.md` "결정할 것"의 둘이다: 5번 평가 비용(144회를 줄일지)과 6번 `cyber check` 제한
    모드(`meta.load` · URL import를 막는 기본값 + `--allow-*`).
  - 8단계 평가: 같은 문서 "평가" 절. 과제 8개 × 조건 3(스킬 없음 / `--for-agents` / 스킬 설치) × 모델 × 3회다. 판정
    도구는 Cyber 스크립트로 만든다. 결과는 `docs/study/agent-skill-eval.md`에 이어 쓴다. 이 파일에는 3단계 스파이크
    결과가 이미 있다.
  - 안내를 고친 뒤에는 `zig-out/bin/cyber doc --skill --source > skills/cyber-lang/SKILL.md`를 돌린다(cli 테스트가
    비교). 안내에 `##` 절을 더하면 `src/doc_cli.zig`의 `skill_sections` · `skill_refs`에 넣는다. 새 std 모듈은 안내
    "Modules"에 `- `name`: ...` 항목이 있어야 cli 테스트가 통과한다(`docs/dev-notes.md`의 해당 줄).
  - `task verify`는 이 작업 때 약 9분이었다. 스파이크용 모델은 opencode · omp에서 `google/gemini-3.6-flash`만 됐다.
    opencode 무료 · OpenRouter `:free` · HF · cerebras는 키 만료 · 권한 · 결제로 실패했고, groq는 요청 크기를 넘었고,
    omp의 기본 cerebras 모델은 보관됐다. 유료일 수 있어(회당 약 $1) 쓰기 전에 사용자에게 알린다.
- [ ] N-220: `if` 식이 고른 원소 빌림을 지역 변수에 담으면(`o := if (i < n) &xs[i][0] else &d`) 고르지 않은 쪽의
  인덱스도 읽어 panic한다(`sema_alias.holdSliceBuffers`). 재현은 `docs/study/repro/n220_branch_index_read.cy`.
- [ ] N-223(평가 순서, 전부터 있음): 빌림을 돌려주는 인자가 뒤 인자보다 늦게 실행된다. 재현은
  `docs/study/repro/n223_borrow_arg_order.cy`.
- [ ] borrow의 열린 구멍을 고친다. 목록과 재현 파일은 등록부
  `docs/study/10-findings-register.md`의 '빌림의 열린 구멍' 절에 있다. N-179 · N-180은 2026-12-25에, N-225 · N-181 · N-221 · N-174 ·
  N-175 · N-226은 2026-12-28에 닫았다.
  - 남은 것은 벡터 · 맵 안의 관리형 slice를 빌려 준 `scope` 호출(N-240), `scope` 결과를 바로 인자로 넘기거나
    전역 참조를 인자로 준 것(N-241), 지역 변수가 아닌 `str` 키의 맵 안 slice 원소 빌림(N-242)과 참조가 가리키는 리스트의
    원소(N-54), 평범한 데이터 원소를 빌린 채 빌림으로 안쪽 slice를 바꾸는 것(N-239)에 남은 꼴이다.
  - 닫을 때는 `src/test/memory`에 시험을 넣고(`behavior_test.zig`에 등록), 등록부의 표와 행,
    `docs/releases/unreleased.md`를 고친다.
- [ ] 문서와 주석을 다듬다가 찾은 버그를 고친다(2026-12-24, 코드는 손대지 않음). 원인과 재현은 등록부 6절의 각 행에
  있다.
  - 먼저 볼 것(N-190은 2026-12-25에, N-191 · N-192는 2026-12-28에 닫음): N-189(`%S str` · `%F float` · `%N ?int`의
    컴파일러 중단)
  - 그다음은 N-193 · N-194, N-197 ~ N-200이다. N-195(Linux `os.num_cpus`), N-196(Windows
    `os.get_env`), N-235(`error`가 `int` 자리에 들어감)는 2026-12-27에 닫았다.
- [ ] N-186: `%T type` · `%N int` 오버로드에 실행 시간 값을 넘기면 다음 오버로드로 가지 않는다(`sema_func.evalCtArg`).
- [ ] N-187: `src/tokenizer.cy`에 N-156의 고침(보간 중괄호 뒤 `after_whitespace` 지우기)을 옮긴다.
- [ ] N-188: 템플릿 안에서 타입 매개변수를 오버로드된 템플릿에 넘기는 호출이 컴파일 오류다.
- [ ] 람다가 잡은 참조의 `m[k]`: `&&` 메서드를 부르면 'Expected parent local.'이다. panic 문구의 자리 이름도
  `n.inner.c.inner`로 틀린다.
- [ ] 새 `.cy` 시험을 `behavior_test.zig`에 등록하지 않으면 조용히 빠진다(N-147). 목록에 없는 파일을 잡는 검사를 둔다.
- [ ] Data 예제 2차 마찰의 남은 것(`docs/decisions/project_data_examples.md`의 "마찰" 절): `case` 필드 오류 문구, 보간
  상수, 같은 줄 `!else |err| fail()`, `str.trim`의 문자 집합. std 쪽 다섯(`csv.parse_rows` · `keep_blank`, `any` · `all` ·
  `index_by`, `term.display_width`, `fmt`의 `exp`와 `digits` 자동 지수, 10진만 받는 `float.parse`)은 브랜치
  `std-example-friction`에서 고쳤다(2026-12-26, `project_example_friction_std.md`).
- [ ] 본문 없는 choice case가 든 함수를 `const`로 평가하면 'CompileError: Unsupported'다. 실행 시간에는 된다(`cte.zig`).
- [ ] CI macOS x64 Debug 시험이 가끔 멈춘다. 0.5.9와 0.5.13 릴리스 run에서 30분 넘게 멈췄고, 재실행은 통과했다. 멈춘
  시험의 이름을 모른다. job에 `timeout-minutes`를 두고 시험 이름을 남기는 방법을 찾는다.
- [ ] `s.spawn`의 남은 한계(`project_scope_spawn.md` N-122 절): 대기 없이 `resume`만 도는 수동 fiber 안의 scope는 취소
  뒤에도 블록 뒤 코드가 돈다. 취소 중 `@deinit`이 그 전에 띄운 스레드를 `await`하면 panic한다(의도한 동작, 문서화함).
- [ ] `for xs |&&x|`의 남은 한계(N-123): 람다 안에서 복사 캡처의 필드에 쓰기, `&&self` 메서드 호출, 명시한
  borrow(`p := &&d`)는 검사하지 않는다. 같은 receiver의 다른 필드에 exclusive borrow를 겹치지 못한다(기존 borrow
  검사기의 필드 구분 한계). LSP의 hover · goto · highlight · rename은 `|&&x|`에서 원본 위치로 맞다(`src/lsp/test.zig`
  시험 추가).
- [ ] MIR 2단계의 잔여(작음): 인라인 몸체 안 호출의 인자 칸 배치, 컴파일 시간(`setSiteLayout` · `Type.size` · 합치기),
  `bc_emit.zig`에 남은 트리 시절 구조(`GenValue`, `Proc`당 `Block`, `bc_local_map`). 3단계(데이터 흐름, move · drop
  정리)의 계획은 `docs/specs/2026-12-14-mid-ir-plan.md` 4절에 있다. 시작 전에 7절의 2 · 3을 사용자에게 묻는다.
- [ ] 열린 N 항목(등록부 6절 현황): 메모리 안전은 사용자 `@send`가 만든 자원의 소유(N-126). 평가 순서는 `str` 전역 변수
  `+`의 왼쪽(N-80), 값이 없는(void) 인자(N-81), borrow를 돌려주는 인자가 받는 쪽을 바꾸는 꼴(N-136), 취소된 제자리
  메서드의 값 유실(N-137). 한계는 불러온 모듈의 힙 값 전역 변수를 세션의 panic 뒤나, 세션이 아닌 VM의 다음 eval에서
  쓰기(N-135), 사용자가 정의한 인덱스 연산자가 돌려준 자리의 제자리 호출(N-138), 스레드를 멈추는 중에 온 호스트 중단
  요청의 유실(N-139). cancel 누수는 반환 칸의 값(N-65), 원소 읽기 인자(N-69), 자리 호출(N-71). 그 밖의 누수는 pinned
  클로저의 함수 포인터 사본(N-83)과 시작 안 된 `Thread`(N-125).
- [ ] 후보(미재현, N-100 리뷰): `callFunc`가 `ensureTotalStackCapacity` → `growStackPrecise`를 부르면 pc가
  `unreachable`에 닿을 수 있다.

## 사용자 결정 대기

- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈의 위치, netpoller 시기, DB
  순서
- [ ] `project_os_files.md` 끝 "예제가 드러낸 다음 후보"의 남은 것: 바이트 크기 포매터, `main` 오류의 trace 위치, wasi의
  `os`(지원 대상에서 빼고 컴파일 오류로 막는 안을 제안함), `Result.is_ok()` · `is_error()`
- [ ] JIT를 시작할지(관문): `docs/specs/2026-12-24-jit-plan.md`. JIT 앞의 VM 최적화(1 ~ 3단계)는 2026-12-25에 마쳤다.
  계산 벤치의 시간이 0.62배가 되었다(Python의 0.32배, Lua의 0.70배). 첫 조건 "바이트코드가 CPU의 절반 이상"은 도는
  시간으로 셈하면 예제 15개 가운데 12개로 참이고, 컴파일을 넣으면 4개로 거짓이다. 어느 쪽으로 셈할지 먼저 정한다(9절
  6번). 0단계의 5 · 6번(프레임 규약 실험, 대표 스크립트 목록)도 남았다. 관문 앞에 둘 일은
  `docs/specs/2026-12-25-perf-next-plan.md`에 계획했다. 그 문서는 컴파일을 넣어 셈하기를 권한다. 1단계(std 기본 연산)는
  2026-12-25에 마쳤다(네 벤치 기하 평균 0.61배, 진행 기록은 계획 문서 6절). 2단계 1번(`len()` · `s[i]` · `str_order`를
  VM 명령으로)도 마쳤다(`str <`가 `==`의 1.21배). 2단계 2번(`copy_str` · `dtor_str` 쌍 지우기, `src/mir_pair.zig`)도
  2026-12-26에 마쳤다(네 벤치 명령 0.44배, `map/count` 27.2 → 20.8 ms). 2단계 3번(값 캡처 루프의 원소 사본 쌍,
  `src/mir_elem.zig`)도 2026-12-26에 마쳤다(`call/closure` −12.0%, `trait/shapes` −12.7%,
  `project_rc_pairs_across_calls.md` 끝 절). 다음 후보는 2단계 4번(평가 순서의 숨은 복사)과 5번(매개변수 borrow 추론,
  결정 문서 먼저)이다. 남은 쌍의 대부분이 5번에 걸려 있다. `&str`끼리 `==`가 아직 안 되는 틈도
  계획 문서에 적었다.
- [ ] numpy 같은 배열 모듈: 언어 준비는 2026-12-21에 끝났다(`!=` 메서드, 사용자 타입의 섞인 범위 인덱스, 비교 검토
  `project_std_ndarray_survey.md`). 용도 · 차원 · BLAS · 모듈 이름과 `Range` step은 사용자가 0.6 이후로 미뤘다.
  `random`의 가중치 선택과 비복원 추출도 그때 한다.
- [ ] tars-agent: 능력 결과를 닫힌 error set으로 할지 정한다(그쪽 `docs/TODO.md` 60행).
- [ ] `toml.decode(F, 'x = 1e400')`의 `float` 필드가 `inf`가 된다. `json`과 `csv`는 같은 수에 오류를 낸다. Python의
  `tomllib`은 `inf`다. 오류로 바꿀지 정한다.
- [ ] 매뉴얼과 구현이 다른 것(2026-12-24, 문서를 다듬다가 찾음). 어느 쪽을 고칠지 정한다.
  - `use rf = os.read_file` 같은 별칭: 매뉴얼은 다른 모듈에 보이지 않는다고 적었지만 `eng.rf(...)`로 부를 수 있다.
  - trait의 기본 메서드와 이름이 같은 필드: 매뉴얼은 기본 메서드가 빠진다고 적었지만 컴파일 오류다.
- [ ] 다시 쓰지 않고 남긴 오류 문구 47개(2026-12-24). 'TODO', 'Unsupported', 'Expected parent local.'처럼 구현되지 않은
  기능이나 컴파일러 내부 상태를 말하는 것이다. 자리마다 새 문구를 쓸지, 'Internal error: ...'로 묶을지 정한다.
- [ ] effect 시스템의 R 채널: 지금은 서비스 trait + `Env` struct 관용구를 쓴다(A안). 암시적 context 파라미터(B안)는 설계
  문서가 없다.

## 다음 에이전트에게

borrow 마감은 끝났다. 시험 케이스의 기대값은 `cyber`의 stderr를 `--cytest: panic|error` 꼴로 옮겨 만든다. 전수 비교는
`git worktree add`로 기준 커밋을 따로 빌드하고 `xargs -P 6`으로 `cyber compile`을 돌린다. 구현마다 Fable 리뷰, 문서
반영, 커밋을 한다. Fable 리뷰는 `git archive <커밋>`으로 따로 빌드하게 해야 작업 트리의 수정과 섞이지 않는다.

- `core.cy` 줄이 밀리면 시험의 `core:N`을 `python3 src/tools/remap_core_lines.py`로 한 번 갱신한다. 두 번 돌리면 두 번
  밀린다.
- spawn을 쓰는 시험은 wasm에서 'unsupported'라서 `behavior_test.zig`의 스레드 묶음(`scope_spawn.cy` 근처)에 등록한다.
- `task verify`는 약 9분이다. 도는 동안 src를 고치지 않고, rc를 확인한 뒤에만 커밋한다.
- Zig `Thread` 구조체에 필드를 더하면 ZThread 패딩 compileError가 난다. VM 쪽 상태는 큐나 상태 구조체에 둔다.

## 열린 구멍 · 작은 할 일

- N-240 · N-241(2026-12-28, N-174 작업과 리뷰, 전부터 있음): `scope` 호출이 인자의 벡터 · 맵 안 리스트 원소를 빌려 주면
  표시하지 않는다(N-240). 결과를 바로 인자로 넘기거나(`h(1, t.fm())`) 전역 참조를 인자로 주면(`fstp(gp)`) 결과가 빌린
  원소를 표시하지 않는다(N-241). 재현은 `docs/study/repro/n240_*` · `n241_*`.
- N-239(2026-12-28, N-221 작업 중, 전부터 있음): 평범한 데이터 원소의 빌림(`t := &o.*[1][0]`, `[][]int`)은 바깥 버퍼만
  표시해서, 빌림을 거친 안쪽 slice 교체(`p.* = {}`)가 해제한 메모리를 읽는다. 재현은
  `docs/study/repro/n239_plain_elem_buffer_free.cy`.
- N-237 · N-238(2026-12-28, N-181 리뷰가 찾음, 모두 전부터 있음. N-236은 같은 날 닫음): 사용자 `hash`가 `suspend`한 동안 취소하면 맵 원소 대입이 새고(N-237), `G[k] = G[k] + 1`이 키를
  찾지 못해 panic한다(N-238). 재현은 `docs/study/repro/n237_*` · `n238_*`.
- N-232(열림, 전부터 있음): borrow만 담는 옵션 · choice의 payload borrow(`p := &w.?; w = none` for `w ?&int`).
  `sema_assign.staticCaseCheck`가 struct가 아닌 borrow_only 타입을 뺀다. 칸을 가리키는 borrow에 loan을 따로 걸어야
  한다. N-233(열림, 전부터 있음): 지역 `[N]C`의 span과 원소 borrow가 함께 산다(표시 없음). N-229 · N-230 · N-231은
  `project_case_payload_borrows.md`로 닫았다. N-234(열림, 전부터 있음): `if` 식을 인자로 바로 넘긴 원소 borrow는 호출
  동안 표시가 없다.
- borrow: 제네릭 함수의 borrow가 남았다(`project_borrow_model.md`). 지역 변수에 담은 borrow의 실행 시간 표시는 N-1로
  끝났다.
- partial vector의 `==`는 막혀 있다(문서화함). 넣는다면 `.vector`처럼 통째로 비교하지 않고 길이와 원소별로 비교한다.
  꼬리가 초기화되어 있지 않기 때문이다. `print([3]C)`가 `@copy` 있는 원소를 15번 복사한다(`to_print_string` 복사 경로의
  특성, `dump`는 3번).
- F-225: `AsSpan[%T]` 추론이 없다. infer 자리만 다른 제네릭 오버로드의 시그니처 오류는 0.5.13에서 재현되지 않았다(등록부
  O-5). 고치면 `random.choice` · `shuffle`에 `Array` · `[N]T` 판을 둔다.
- `Span`을 borrow로 순회할 수 없다(`for v[..] |&e|`, '`[&]int` cannot be iterated by borrow. It has no `next_borrow`
  method.'). 지금은 `&v[i]`를 쓴다. `|&&e|`는 span도 받는다.
- 컴파일 타임 `#for` 순회는 `switch` 안에서만 된다.
- error set의 남은 한계: `project_error_sets.md`.
- `Dir.walk`: 정렬과 깊이 제한이 없다.
- 매뉴얼 목차(`docs/docs.md` 앞 표)에 빠진 절이 열여섯쯤이다(동작에 영향 없음).
- agent-guide.md의 정렬 예(최상위 `c := &counts`)는 세션에서 거부된다. 세션에서도 되는 예로 바꿀지 볼 만하다.
- `parse_args`: `-min 3`(띄어 쓴 값)은 `min`이 빈 값이 된다. 사용법(usage) 생성이 없다. 종료 코드 2 경로는 behavior 시험
  밖에 있다.
- 작은 것: `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만 됨, `?.` 뒤 LSP
  완성 미확인, `Duration.truncate` 없음.
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 시험 `modules/os_cmd.cy`는 Windows에서 건너뛴다(`os_cmd_pipe.cy`는 돈다).
- 다시 걸리면 볼 마찰(결정 대기 아님): generator 안 `for` 너머 `yield`, generator를 slice로 모으기, slice `map`, 튜플
  분해, 두 분기가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).

## 0.5.11 리뷰가 남긴 것 (다음 패치 후보)

- 한도 아래의 리터럴에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables'다. 큰 리터럴은 2026-12-22에
  풀었다(N-127, `project_compiler_limits.md` 끝 절).
- N-125 시작 안 된 `Thread`의 누수, N-126 `@send`가 만든 자원의 소유(`Trap`에 owner를 옮기는 `@send`. `File`은 끝)
- 과부하에서 `http.get`이 가끔 `error.Unknown`을 낸다(재현 불안정, `waitConnected`의 errno 매핑 의심).
- Linux `connectIp`의 `SOCK_CLOEXEC` 원자성
- O-21의 `memsetz`가 작은 구조체 생성을 ~40% 느리게 한다(빈칸만 지우는 안). cte의 `=> return`이 'Unsupported'다.
- 산술 체인은 2026-12-22에 풀었다(N-128, `project_compiler_limits.md` 끝 절). 남은 것은 셋이다. `str` `+`와 연산자
  메서드의 체인은 단마다 숨은 지역 변수를 쓴다(약 250항, 위 리터럴 항목과 같은 뿌리). `and` · `or` 체인은 여전히 단마다
  한 단씩 중첩된다. `const X = Y + Y + ...` 초기값은 cte가 재귀해 Debug 16 MiB worker에서 800항쯤부터 크래시한다(전부터
  있었고, 파서 한도만 받는다).
- `switch` 안의 `#for 0..2 |i|:`가 설명 없는 'CompileError: Unsupported'다(범위 위치, N-63 리뷰가 만남).
- N-61 뒤처리: 원소 borrow를 담는 지역 변수의 표시가 반복당 약 25 ns 든다. `@borrow_push`의 `what`을 panic 때만 만들거나
  한 문장의 표시를 묶어 줄일 수 있다.
- 인덱스 루프의 N-46 오탐을 sema 기록(주인에 대한 `&&` · 대입 · move)으로 판정하는 방식

## 빌림 다음 할 일

마감 계획은 끝났고 N-58도 닫았다. 열린 구멍은 등록부의 '빌림의 열린 구멍' 절에 있다. 안전 쪽으로는 조건 인자의 안쪽
분기에서 나는 오탐이 남았다.

## 성능 작업 (2026-12-28 끝남)

`docs/specs/2026-12-25-perf-next-plan.md`의 0 ~ 3단계를 마쳤다. 사용자가 2026-12-28에 할 일은 끝났다고 보았다.

- 끝난 것: std 기본 연산, 문자열 intrinsic, 참조 계수 쌍(루프 원소 사본 포함, `6deed4ee`), 할 일 없는 패스 건너뛰기,
  레지스터 배정, `memset`과 큰 객체 채우기 빼기(`019930c1`), builtin 본문 파싱 미루기(`1576f70e`)
- 하지 않기로 한 것: 파싱 · 바이트코드 캐시(`project_precompiled_bytecode.md`), 인라인 줄이기와 첫 호출 코드 생성
  (`project_lazy_codegen.md`), JIT 관문 다시 재기(계획 6절 끝)
- `1576f70e` · `da96ca74`와 이 정리는 아직 push하지 않았다

## 시도했으나 실패한 / 피할 접근

- `deepRef`에 IR 꼴(`.field`, `.unwrap_nz`, `o.?`)을 하나씩 더하는 방식: 리뷰가 같은 계통의 구멍 13개를 더 찾았다(N-42).
  지역 변수로 이어지는 흐름이 너무 많아서(분기 값, `?else` 기본값, borrow의 borrow, `?&T(x)` 변환, 다중 대입, 벡터 원소)
  꼴을 대조해서는 닫히지 않는다.
- trait 호출의 대상을 실행 시간에 표시: 대상의 타입과 크기를 정적으로 몰라 `rangeArgs`(`sema_alias.zig` 앞부분)가 만들지
  못한다. VM 쪽 크기 조회가 필요해 미뤘다(지금은 보관할 때 컴파일 오류).
- `for d.items() |x|`(trait span 순회)를 컴파일 오류로 막는 것: 흔한 유효 코드를 거부하게 되어 하지 않았다(N-43에 남김).
- 시험 함수 안의 지역 변수 이름을 main의 지역 변수와 같게(`r`) 쓰면 N-44 오탐이 main 시험을 깨뜨린다. 새 시험에서는
  이름을 달리 쓴다.
- `use`는 예약어다(시험 함수 이름으로 못 쓴다).

## 핵심 파일

- 실행 시간 표시: `src/sema_alias.zig` `anchorOf` · `findAnchor` · `cloneAnchor`(참조 수신자의 원소), `keptPlaces`(분기
  값 되돌아가기, `readsGoneLocal`), `holdPending`(`_multi` 되짚기), `markLoopBranches`,
  `noteBranchValue`(`alias_global_created`), `holdsMark`
- borrow 검사기: `src/sema_borrow.zig` `checkLoopOwners` · `checkLoopOwner` · `loopKeepsHeldBorrow` · `followedByBreak`,
  `addFieldBorrowLoan`(주인 없는 borrow, `out.p = &G` 오류), `placeThroughShared`(호출 결과 span)
- 쓰기 검사: `src/sema_assign.zig` `semaAssignToIndexStmt`의 `@set_index` 분기. lambda 캡처: `src/sema_local.zig`
  `captureParentLocal`
- 문서: `docs/decisions/project_alias_exclusivity.md` "마감 판정" 절과 세션 3 항목, `project_borrow_model.md` N-46 절,
  `docs/study/10-findings-register.md` 6절 N-52 ~ N-58
