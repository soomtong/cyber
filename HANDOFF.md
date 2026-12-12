# HANDOFF (2026-12-13): 0.5.10 릴리스 뒤, findings N-16 남은 꼴 끝

진행 중인 일과 다음 할 일만 적는다. 끝난 항목은 `docs/history/handoff-archive-2026-12.md`로 옮긴다(2026-12-06까지의 원문도
거기). 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정은 `docs/dev-notes.md`, 결정은 `docs/decisions/INDEX.md`, 발견 이슈는
`docs/study/10-findings-register.md`(F-272, 6절 N-8까지).

## 현재 상태

- 최근 릴리스 0.5.10(2026-12-06, 태그 `c2e4dbd0`, `build-286-c2e4dbd`). 노트 `docs/releases/0.5.10.md`. `unreleased.md`는 머리말만.
- master는 origin보다 앞서 있다: 0.5.10 뒤 성능 커밋(`98a76dea` 닿을 때만 본문 검사, `ebbcc283` extern 트램펄린 등)과
  `c94b6ba7`(CLAUDE.md · 결정 색인), `23dd6bb9`(site checker), `dcfac3b4`(ip country), `fb252be2`. push는 지시 때만.
- 0.5.10 뒤 std 묶음: `559570a3`(Io를 만들 때 environ을 훑음: `unset_env` 뒤 `os.cmd` abort 고침),
  `4a6f737a`(파일 마지막 doc 주석), `365b504a`(1순위 묶음), `d96745d6`(environ 고침을 libc · 비-wasi로 한정: wasm 빌드가
  깨졌었다), `d3a80909`(2순위의 csv · binary · compress와 두 고침). 마지막 전체 verify는 `e1d3da6d`(16단계 모두 rc=0).
- 다른 저장소: cyber.nvim `08d3721`(`[&const]T` 문법 동기화, push 안 함), tars-agent `7d84d87`(TODO에 cyber 변경 반영 항목들,
  push 안 함). 작업 트리 깨끗.

## 앞서 끝낸 일: API 빈틈 2순위(사용자: "2단계 진행하자")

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

## 앞서 끝낸 일: findings N-1(사용자: "열린 구멍 · 빌림 빈틈", "1안으로 진행해")

결정 `project_alias_exclusivity.md` "지역에 담은 빌림". `^T` 뒤 자리의 빌림을 지역에 담으면(`r := &a.*[0]`, 컨테이너 ·
필드 · `scope` 결과 · 다중 대입) 숨은 `_mark`를 문장 뒤에 두고, 정적 주인을 빌린 지역이 없어지면(비어휘적 수명) 끈다.
Fable 리뷰 두 번 반영. 새 컴파일 오류: 바깥 블록 지역이 안쪽에서 받음, 경로에 인덱스 · 호출, 같은 문장의 뒤쪽 호출 · 대입,
`if` · `while` 머리. 함께 고친 정적 구멍 둘(`?^T` `.?`의 주인, 안쪽 블록 재대입이 옛 주인을 풂). 남김: 표시는 문장 단위.
그 밖의 열린 구멍 후보: `Span` 빌림 순회 `for v[..] |&e|`, 제네릭 함수의 빌림.

## 앞서 끝낸 일: findings N-10(사용자: "N-10", "여러 겹 자동 풀기")

`&^H` · 빌림의 빌림에서 멤버 접근 · 필드 대입 · 메서드 호출이 한 겹 남을 때까지 `.*`를 넣는다(`sema_expr.derefToOneRef`,
전에는 bc_gen null panic). 명시 `hr.*.n`과 같은 IR. 인덱스 · `.?` · `.!`는 한 겹만. Fable 리뷰 반영: 함수 값 필드 호출의
수신자 두 번 평가(기존), `&&` 메서드 힌트의 `.*` 수. verify 16단계 통과. 리뷰가 찾은 기존 결함은 findings N-11 ~ N-15.

## 앞서 끝낸 일: findings N-11 · N-12(사용자: "N-11 · N-12 진행해", "혼합: 호출자 표시 + callee 오류")

호출자: `scope` 호출의 receiver가 `^T`(값 인자 또는 `&p`)면 그 뒤 자리(`p.*`)도 N-1로 표시(`scopeReceiver.target`), 빌림
인자로 넘긴 `scope` 호출 결과(`take(first(&h), h)`)도 표시. callee: `scope` 함수가 매개변수 너머 `^T` 뒤 자리의 빌림을
돌려주면 컴파일 오류(`sema_alias.checkReturnHops` · `deepRef`). 결정 `project_alias_exclusivity.md` "`scope` 함수가 돌려준
빌림", unreleased 절. Fable 리뷰 반영(`^H` 복사를 든 struct · `hr2 := hr` 오탐), 저장소 `.cy` 1472개 새 오류 0, verify 16단계 통과.
남은 구멍은 findings N-16.

## 방금 끝낸 일: findings N-16 남은 꼴(사용자: "N-16 잔여")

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

## 앞서 끝낸 일: findings N-41 · N-28 · N-29(사용자: "continue N-41 and N-28, N-29")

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

## 앞서 끝낸 일: findings N-31 남은 지수(사용자: "continue")

- 템플릿 후보가 섞인 오버로드 집합도 고른 것을 기억(`rtOverloads`), 키의 함수 자리를 본문 식별자 `bodyId`로(lambda는
  (노드, `Proc.lambda_sig`, form) 사슬, 결과 추론 lambda도 `setLambdaCtx`가 받은 서명), 맞은 단계 `PickPass`도 기억.
  템플릿 꼴 14겹 11.4 → 1.4초(30겹), typed lambda 6겹 9.7 → 1.5초. 결정 `project_overload_exact_match.md` 끝 절.
- Fable 리뷰 두 번 반영: 결과 추론 lambda의 `func.sig` undefined(잘못된 선택 · 모호성 누락), `switch` 안 `#for` case 전개가
  `ct_block_gen`을 올리지 않던 기존 결함.
- 남김: 부모 후보마다 다른 매개변수 타입을 받는 추론 lambda 사슬(7겹 8.6초). 값싼 인자를 lambda보다 먼저 맞추면 줄 수 있다.
- 곁에 N-40 보안 리뷰: 필드로 만든 span 인덱싱 거부(`64094a73`), 새 finding N-41(ct에서 정수 `Ptr` 역참조 segfault, 기존).

## 앞서 끝낸 일: findings N-40(사용자: "continue from the handoff")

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

## 앞서 끝낸 일: findings N-39(사용자: "배타성 오류")

- 바깥 호출의 수신자 · 앞 인자 · `==` 왼쪽 · 리터럴 빌림 필드가 쥔 자리를 뒤 인자 안에서 `&&`로 빌리면 컴파일 오류
  (`sema_borrow.checkOuterHeld`, `sema_ex_borrow2`와 `ArgBorrows.add`에서). `v.add(reset(&&v))`, `self.v.add(self.zap())`.
- 허용: 읽기만 하는 안쪽 호출, 다른 필드, `&&self` 수신자(`xs.append(xs.pop().?)`), 인덱스 대입 수신자(`Chunk.set_index_rec`),
  원소 수신자. Fable 리뷰 반영(처음 판은 `self`를 못 잡고 스택 관용구 · 인덱스 대입을 거부했다).
- 저장소 · tars-agent · cyber.nvim `.cy` 1594개 새 오류 0(스윕 스크립트 `scratchpad/n39/sweep.sh`, 세션 임시).
- 남김(`project_eval_order.md` 끝 절): 필드는 첫 단계만, 클로저 인자 본문도 잡음, 고정 배열 원소 수신자, 전역 · `^T` 별칭.
- tars-agent `prompt/cyber-subset.en.md`에 오류 안내 한 줄.

## 앞서 끝낸 일: findings N-36(사용자: "continue from the handoff")

- 컴파일 타임 임시 수신자의 `scope` 메서드가 돌려준 빌림이 해제된 값을 가리키던 것. `Compiler.ct_temps`에 두고 문장 끝
  (`cte.evalStmts`) · 컴파일 끝에 해제. 메서드 호출 · `scope` 연산자 메서드 · `scope` `@index`. behavior `meta/ct_scope_temp_recv`.
- 새 finding N-40: ct에서 `id(&P{...})`가 'Expected type `Any`', `first({4, 5})`가 'Unsupported compile-time expression: `init_lit`'.

## 앞서 끝낸 일: findings N-38(사용자: "continue from the handoff")

- 왼쪽 피연산자의 자리 읽기(지역 · 필드 · `p.*` · `self.x`)가 오른쪽 호출 뒤에 읽히던 것(`n + inc(&n)` 8, `k.x + k.bump()` 8,
  `[]int{n, inc(&n)}` `{8, 0}`). 뒤 피연산자에 그 자리를 바꿀 수 있는 호출이 있을 때만 `_seq`로 먼저 읽는다(`sema_move.seqSettle` ·
  `seqMayChange`, `ir.Buffer.borrow_roots`). 이항식 왼쪽, 리터럴 원소, 범위 · `for` 범위 시작, `with Ops` newtype.
- Fable 리뷰 반영: 파괴 IR의 주소는 기록하지 않음(`semaDestructLocal`), settle이 앞 항목도 함께 담음, `NoCopy`는 담지 않음.
- behavior `functions/eval_order_place`, docs.md Operators 절, `project_eval_order.md` "자리 읽기", unreleased 절.
- 남김: 복합 대입 좌변 지역 키(`xs[i] += inc(&i)`), 다른 별칭(`a.x + inc(&b.x)`로 같은 메모리), 복사본의 fiber 취소 누수.
  새 finding N-39(끝).

## 앞서 끝낸 일: findings N-37(사용자: "continue")

- `&&self` 메서드의 컴파일 타임 panic. 원인은 `sema_func.matchPreArgCt` 수신자 갈래가 불일치 뒤 함수 끝으로 흘러 `true`와 정의되지
  않은 값을 돌려준 것. 바로 돌아가게 하고 `&&T` 매개변수는 box 포인터, `&&T → &T` · `&T → T` 강등을 더했다. `heap_value`의
  복사 · 해제 · `copyValueTo`가 borrow를 비소유 포인터로 다룬다.
- Fable 리뷰 두 번 반영: 필드 · 원소 수신자는 그 자리를 빌린다(`cte.evalRecvPlace`, `placeType`로 인덱스 평가 없이 먼저 판정),
  `const` 초기식에서 상수(모듈 한정 포함)에 `&&` 메서드는 런타임 문구로 오류(`checkExBorrowConstRecv`).
- behavior `meta/ct_ex_borrow_method` · `ct_ex_borrow_const_error`, docs.md Inline evaluation, unreleased 절.
- 새 finding N-38(런타임 `k.x + k.bump()`가 왼쪽 필드를 호출 뒤에 읽음, 런타임 8 · ct 7). 남김(N-37 줄): 필드 대입, enum `&` 수신자,
  최상위 `const` ct 오버로드의 모호성 검사 없음.

## 앞서 끝낸 일: findings N-35(사용자: "continue")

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

## 앞서 끝낸 일: findings N-33(사용자: "continue from the handoff")

- 컴파일 타임 지역 · 매개변수의 메서드 호출('Unsupported ct_var'). `cte.evalCallExpr`가 `.ct_var` 수신자를 빌려 넘긴다(인자는 callee로
  복사, `&self`는 지역을 바꾼다). 매개변수는 `setCtParam` 그대로 두고 `funcParamSlot`으로 대입 때 변수로 올리고 수신자일 때 슬롯을
  빌린다(모두 변수로 바꾸면 `type` · `fnsym` 매개변수가 'TODO ct_var' 경로 여럿에 걸려 `meta.has_decl(T, ...)`가 깨졌다).
- `strRecvForCt`: `str` · `&str` 수신자는 `EvalStr`의 `len` · `@index`로(`s.len()`, `s[1]`, `'abc'.last()`), 컴파일 타임 본문 없는
  함수는 'Inline eval: `str.upper` can not run at compile time.'.
- Fable 리뷰 두 번 반영: 대입 우변이 캡처를 선언해 `ct_params`가 재해시되면 쓰던 슬롯이 해제되던 것(지역에도 있던 결함)도 고침.
- behavior `meta/ct_local_method` · `ct_str_method_error`, docs.md Inline evaluation 절, unreleased 절.
- 새 finding N-36(임시 수신자 메서드가 돌려준 빌림이 해제된 값, ct 0 · 런타임 5), N-37(`&&self` 컴파일 타임 panic).
  남김(N-33 줄): 대입 타입 오류의 우변 누수(N-35 경로), `str` 매개변수 `==`, 필드 대입 'Unsupported accessExpr.'.

## 앞서 끝낸 일: findings N-34(사용자: "continue from the handoff")

- choice 값의 `const`가 컴파일러 panic이던 것. cte가 choice case 호출을 직접 만든다(`cte.callSymCt` → `heap.newChoice`, 전에는
  `callSym`이 런타임 IR을 돌려줌), `heap_value.copyValueTo` · `ct_inline.value`에 choice 갈래, `isConstExpandable` · `isConstEligible`이
  choice · option을 받는다(`const N ?int = 3`도 이제 된다). `cunion` 상수는 'A `cunion` value can not be made at compile time.',
  변수 너머 호출(`const X = gf(1)`)은 panic 대신 'Expected compile-time value.'.
- behavior `types/choice_const` · `cunion_const_error`, `meta/ct_call_global_func_error`, docs.md Constants 절, unreleased 절. Fable 리뷰 반영.
- 남김(findings N-34 줄): ct 비교 `A == Shape.mid(7)`, 점 추론 `.mid(8)`, 타입보다 앞선 상수의 선언 순서. 새 finding N-35(ct에서
  `EvalStr` → `?str` 변환 없음 · 오류 경로 1바이트 누수).

## 앞서 끝낸 일: findings O-21(사용자: "continue from the handoff")

- 값의 패딩 바이트를 0으로. `gen_init_to`가 필드가 덮지 않는 바이트를 첫 빈칸부터 마지막 빈칸까지 `memsetz` 한 번으로 채운다
  (`push_zero_gaps`), 배열은 원소 뒤 꼬리. `gen_init_regs` 빠른 경로는 필드가 타입을 꽉 채울 때만(리뷰가 찾은 구멍:
  `Shape.mid(7)` · `U.i(7)` · `!T` error 쪽). `cunion` case 대입은 전처럼 나머지를 둔다. Debug 좁은 struct 루프 약 4% 느림.
- behavior `types/struct_padding_zeroed`, unreleased 절, docs.md 메모리 배치 · `cunion` 절.
- 새 finding N-34: choice 값의 `const`가 컴파일러 panic(위에서 끝냄).

## 앞서 끝낸 일: findings N-30(사용자: "continue from the handoff")

- 컴파일 타임 평가의 메모리 상한. 컴파일러 힙의 allocator를 `Compiler.eval_account`(`MemAccount`)로 감싸 `Heap.reserve`의
  `reserveEval`이 컴파일 하나에 늘어난 살아 있는 바이트 256 MiB · 할당 누계 4 GiB에서 거절, `cte.evalExpr`(가장 안쪽 식)이나
  `zErrConstEvalFunc2`가 'Compile-time evaluation uses too much memory. ...' · '... allocates too much memory. ...' 컴파일 오류로
  바꾼다(`reportEvalMemory`). 남은 거절은 `Compiler.compile` catch가 보고. 커밋 `4e0058bb`, 전체 verify 16단계 rc=0.
- Fable 리뷰 반영: 힙이 풀기만 하는 것(템플릿 인스턴스 · `ct_params`)은 `Heap.table_alloc`, `reserveEval`은 부호 있는 차이,
  끊긴 평가는 `eval_abandoned`로 sweep, 문구 둘로 나눔. verify가 찾은 wasm32: 64비트 atomic 없음 · 포화 덧셈은 `u64` 비교로.
- 결정 `project_compiler_limits.md`, behavior `meta/ct_eval_{memory,alloc,memory_convert}_error`, lib-test 리셋 뒤 한도.
- 새 finding N-33: cte 지역 `str`의 메서드 호출(`t.len()`)이 'Unsupported ct_var'(기존 결함).

## 앞서 끝낸 일: findings N-32(사용자: "continue")

- 한 글자 리터럴에서 `int` · `str` 오버로드가 선언 순서로 갈리던 것. 정확 단계에서 문자열 리터럴(여러 줄 포함)은 정수 · raw
  매개변수에 정확 일치가 아니고(`literal_fits_exact`), 변환 단계에서 리터럴을 rune으로 받을 후보(`?T` · `!T` 안 포함,
  `takesRuneLiteral`)를 뒤로 미룬다(`rune_rounds`, `plainRtOverloads` 집합만: 템플릿이 있으면 `byte('/')`가 `@init(x %T)`로 갔다).
  모호성 프로브도 같은 순서 · `interchangeableSigs`가 `int` 대 `?str` 면제. 실패 보고 후보는 `betterMismatch`로 전과 같게.
- 바뀐 값: `bool('1')`이 `false`, `regex.Captures['y']` panic 고침. `?str` · `!str` 둘 다면 모호성 오류. tars-agent `prompt/cyber-subset.en.md`
  · agent-guide에 한 줄(tars-agent 커밋, push 안 함).
- 남김: 괄호 리터럴, 컴파일 타임 호출, 템플릿 · ct 전용 후보가 섞인 집합.

## 앞서 끝낸 일: findings N-31(사용자: "continue")

- 겹친 오버로드 호출의 분석이 깊이에 지수(후보 셋 14겹 Debug 12초)이던 것. 안쪽 호출이 고른 오버로드를 가장 바깥 매칭 동안
  `Chunk.overload_picked`에 적고(키: 노드 · FuncSym · 본문 함수 · ct 세대 · resolve 문맥 `resolveCtxId`), 다시 분석할 때 그 하나만
  같은 단계로 맞춘다(`matchPickedOverload`, 실패하면 전체). 대상은 `plainRtOverloads`(템플릿 · ct 전용 없음)와 `!req_value`.
  14겹 0.6초. 결정 `project_overload_exact_match.md` 끝 절.
- 시험에서 찾은 함정: 템플릿 타입 필드 기본값은 인스턴스마다 같은 노드라, resolve 문맥 없이 기억하면 `Box[int]`가 `foo(float)`을
  변환으로 골랐다. `ambiguity_checked` 키에도 문맥을 더해, 한 호출의 인자로 쓴 다른 인스턴스의 기본값도 모호성 검사된다(깨지는 변경).
- 남김: 템플릿 후보가 섞인 집합(14겹 8초), 오버로드 호출의 lambda 인자 안 중첩(6겹 15.7초).
- 새 finding N-32: 한 글자 리터럴에서 `int` · `str` 오버로드가 선언 순서로 갈림(매뉴얼은 '먼저 문자열').

## 앞서 끝낸 일: O-20 보안 리뷰 반영 · findings O-22(사용자: "continue from the handoff")

- `77cf64e0`(O-20 후속, 자동 보안 리뷰): 오버로드 프로브가 버린 ct 단계를 되돌리기만 해서 겹친 오버로드 인자가
  (후보 수)^(깊이) × 1000000단계를 쓰던 것. 되돌리지 않는 `Compiler.ct_eval_work`를 4000000에서 끊고(`MaxInlineEvalWork`),
  `checkAmbiguousCallArgs`의 두 catch가 `ct_limit_reached`면 오류를 삼키지 않는다. behavior `meta/ct_eval_work_error`(Debug 약 8초).
  Fable 리뷰가 찾은 새 finding N-31: ct 평가 없이도 겹친 오버로드 호출의 sema가 깊이에 지수(후보 셋 14겹 Debug 12초).
- `360a947d`(O-22): 시프트 횟수가 폭 이상이면 `<<` · `>>`는 0(Go와 같음, `asr`은 이미 부호), 음수 횟수는 큰 횟수. `LSL` · `LSR`
  핸들러가 `right > 63`, `.lsl`도 `gen_width_binop`(좁은 횟수 zero-extend), cte · `fold_const_int`도 같다. 깨지는 변경
  (`1 << 64`가 1 → 0). behavior `core/int_shift_count`, `number_const_ops` 기대값 변경. study 05장 · README 메모 갱신.

## 앞서 끝낸 일: findings O-20(사용자: "continue from the handoff")

cte에 평가 예산이 없어 큰 범위 `for` · 넓은 재귀가 컴파일러를 끝없이 붙잡던 것. 컴파일 하나에 반복 · 호출 1000000단계
(`sema_resolve.countInlineEvalStep`, `Compiler.ct_eval_steps`), 템플릿 인스턴스 50000개(`countTemplateInstance`, Fable 리뷰가 찾은
재귀 템플릿 지수 우회). 계측한 정상 최대는 2181단계 · 2298개. 곁에: cte `for` 안 `return`이 루프를 끝냄, 오버로드 매칭 · 모호성
프로브가 버린 분석의 단계 복원, 한도에 닿으면 오류 복구 멈춤(`ct_limit_reached`), `cl_find_type` · `cl_expand_type_template`에서
셈 초기화. docs.md 예 `fib(30)` → `fib(25)`(깨지는 변경). behavior `meta/ct_eval_steps_error` · `ct_eval_steps_overload` ·
`ct_eval_loop`. 결정 `project_compiler_limits.md`. 리뷰가 찾은 새 finding N-30(cte 값 크기 무제한 → 7 GB 뒤 `@intCast` abort).
남김: 호스트 interrupt를 컴파일 중에 보지 않음, 올리는 수단(`@setEvalBranchQuota` 식) 없음.

## 앞서 끝낸 일: findings O-18 · O-19(사용자: "continue from the handoff")

- O-18(`ac761782`): 블록 둘째 줄부터 탭 · 공백이 바뀌면 문구가 반대이던 것. `consumeNextLineIndent`가 `req_indent`를 본다. 리뷰 반영:
  최상위 탭 줄은 'Unexpected indentation.'. behavior `syntax/next_line_*_error` · `root_tab_indent_error`.
- O-19(`f78d0834`): 결과 타입 추론 lambda 중첩이 깊이에 지수(ReleaseSafe 20겹 3초 → 0.01초, 40겹 0.01초). `Proc.lambda_ctx`(부모
  문맥 · 노드 · 서명 · form intern, `sema_local.setLambdaCtx`)로 `Chunk.infer_ret_memo`. 문맥 공유 조건 `LambdaAt`(resolve 스택 길이 ·
  ct 지역 수가 부모 lambda 때와 같음). Fable 리뷰 두 번 반영(템플릿 필드 기본값, `#if` 뒤 lambda, `#for` 캡처 안 lambda). 곁에 `#for`
  반복마다 `ct_block_gen`을 올림(O-23 메모가 반복을 구별 못 하던 기존 결함). 결정 `project_compiler_limits.md`, lib-test, behavior
  `functions/lambda_infer_nested`. 남김: `#for` 안에 겹겹이 든 추론 lambda는 여전히 반복마다 새 문맥(정확하지만 메모 없음).

## 앞서 끝낸 일: findings O-23(사용자: "continue from the handoff")

호출식 인자(`h(get())`)의 오버로드 모호성 검사가 건너뛰어져 선언 순서가 결과를 정하던 것. 호출식 인자를 대상 없이 한 번 분석해
`Argument.probe_resolved`로 후보마다 변환만 맞춰 본다(`sema_func.checkAmbiguousCallArgs`). 중첩 호출의 지수 증가를 막는 메모
`Chunk.ambiguity_checked`(노드 · 함수 · ct 블록 세대, 바깥 매칭이 끝나면 비움). 힌트의 결과 타입은 `as[!int] x`. Fable 리뷰가 찾은
`#for` 메모 회귀와 `borrow_pending` 거짓 빌림 오류를 고침. 결정 `project_overload_exact_match.md` 끝 절, behavior 셋, 전체 1417 통과.
남김: 람다 · 블록 · 그 밖의 식(`a + b`) 인자는 여전히 미검사.

## 앞서 끝낸 일: findings N-26(사용자: "go on")

오버로드된 함수 이름 값이 문구 없는 'AmbiguousSymbol'(`sema_expr.symbol2`가 문구 자리에 이름을 넣음)이던 것. 대상이 함수 타입
(`fn` · `Func` · `&OpaqueFunc`와 옵션)이면 서명이 맞는 오버로드 하나를 고르고(`overloadForTarget`, `xs.sort(less)`), 아니면 쓴 경로
(`S.m`, `sema_expr.symbolOfAccess`)와 대안을 적은 오류. behavior `functions/overload_func_value` · `_error`, docs.md 오버로딩 절. Fable
리뷰 반영. 기존으로 남김(사용자: 등록만 하고 나중에 점검): findings N-28(`Foo[twice]` 템플릿 인자의 오버로드), N-29(`&twice` · `&one` 문구).
캐시 정리로 `.zig-cache`를 통째로 지웠다(83G).

## 앞서 끝낸 일: findings N-27(사용자: "nice go next n 27")

`fnsym(...)`이 별칭 밖에서 파스 오류이던 것. 파서가 타입 자리 · 식 어디서나 `parseFuncSymType`. 곁에 매개변수 · 반환 · 람다의
`fnsym`(별칭 포함, 0.5.10부터) 'TODO: .func_sym size' panic을 `sema_type.checkSigType` 오류로, 벡터 원소 · 결과 · case payload의
크기 없는 타입을 `requireSize`로. docs.md `fnsym` 예를 돌아가게 고침. behavior 셋 추가, 전체 1412 통과. Fable 리뷰 반영. 남김(findings
N-27 줄): `fn(Fn1) -> int` 통과, `!Fn1` 오류 위치 core, 함수 템플릿의 `fnsym(T)`. 

## 앞서 끝낸 일: findings N-25(사용자: "continue")

`fn g(x foo)`(해석된 함수 이름을 타입 자리에)가 'TODO: .func_sym size' panic이던 것. 괄호와 무관했다. `cte.deriveCtExprType2`가 함수
심볼을 크기 없는 `funcsym` 타입으로 바꾸던 갈래를 지워 언제나 'Can not derive type from `foo`. Found `func`.', `builtinTypeOverFunc`는
괄호를 지난다. 깨지는 변경: `type W[const F foo]`(문서에 없던 용법)도 오류, 대안 `fnsym` 별칭(docs.md · unreleased). behavior
`functions/func_as_param_type_error` · `func_as_const_param_type_error`. Fable 리뷰 반영(api.json 차이 없음). 새 항목 N-27(docs.md
`const HASH fnsym(K)->int` 예가 파스 오류).

## 앞서 끝낸 일: findings N-23(사용자: "continue from the handoff")

`fn float()`가 있는 모듈에서 `^float` · `!float` · `error!float`이 함수를 집어 컴파일 오류이던 것. `cte.evalTypeOperand`(추론 평가 +
`builtinTypeOverFunc`)를 `.ref` · `.error_union` 자식 · `.lnot`에 썼다. behavior `functions/func_named_like_type`에 사례, docs.md 예,
unreleased 절, `project_std_random.md` 한 줄. Fable 리뷰: 결함 없음. 리뷰가 찾은 새 항목 N-25(`fn g(x (float))` 컴파일러 panic
'TODO: .func_sym size', 괄호 타입은 보정 없음), N-26(오버로드한 `float`의 값 자리 `!float`이 문구 없는 `AmbiguousSymbol`).

## 앞서 끝낸 일: findings N-24(사용자: "N-24 진행해")

64 KiB 넘는 값 타입 · 512 KiB 넘는 프레임이 bc_gen의 u16 캐스트에서 호스트 panic하던 것. 값 타입 65535바이트
(`sema_type.checkValueSize`, 레이아웃 여덟 곳, `[N]T` 곱 넘침 검사), 프레임 65535슬롯(`bc_gen.reserve_reg_at`, 임시는 `c.curNode`,
인라인 중이면 함수 위치) 컴파일 오류. Fable 리뷰가 찾은 조용한 오답도 고침: `genAddressOfField`의 `add_i16`이 32768 이상 오프셋을
부호 확장(`&p.c`가 엉뚱한 주소) → `const_64` + `add`. `resolveStructFields` 실패 시 `resolving_struct` errdefer, bc_gen의
`pushChunkResolveContext` caller를 null로(오류마다 붙던 파일 첫 줄 trace 제거). behavior 4개(`types/struct_too_large_error` ·
`vector_too_large_error` · `value_size_limit`, `functions/frame_too_large_error`), docs.md 한계 절, agent-guide 한 줄, unreleased 절,
결정 표 두 줄. 남김: 감싸는 타입(`?T`, `FutureValue[T]`)이 한계 가까운 `T`에서 core 안 위치로 오류(문서에만 적음).

## 앞서 끝낸 일: findings N-22(사용자: "continue from the handoff")

`^^^...T` 컴파일 시간이 겹마다 두 배이던 것. cte `.ref`가 자식을 `eval`한 뒤 `expand_template_ast`로 다시 평가했다. 평가한 값으로
`expand_template2`(placeholder면 `infer_t`). lib-test `Nested pointer types compile in linear time.`, unreleased 절,
`project_compiler_limits.md` 검증 줄. `[]`는 겹마다 Slice 인스턴스 약 35 ms(Debug)로 선형이라 둠. Fable 리뷰: 동등, 결함 없음.
리뷰가 찾은 새 항목 N-23(`^float`만 `builtinTypeOverFunc` 보정 없음), N-24(`[2]` 16겹 값이 `reserve_reg` panic, 값 크기 한계 없음).

## 앞서 끝낸 일: findings N-21(사용자: "continue from the handoff")

깊은 중첩 · 긴 체인이 컴파일러 네이티브 스택을 넘겨 segfault하던 것. sema 중첩 256단(`sema.enterNest`, `Compiler.sema_nest`) · 파서
1000단(`Parser.enterNest`, 왼쪽 체인 · 함수 타입 반환 · `use` 경로 포함) 컴파일 오류, `Lifetime`을 `packed struct(u16)`(블록 깊이
u14, `if` 문 130겹 abort 고침), CLI · LSP · 테스트 실행 파일 메인 스택 64 MiB(`build.zig` `setMainStack`, wasm 제외).
`project_compiler_limits.md` 표 · 검증, unreleased 절. Fable 리뷰 반영. 남김: cte · 타입 자리는 파서 한계만, wasm 스택에서 256단
미검증, worker(16 MiB) Debug의 `cy.eval`. 리뷰가 찾은 새 결함 N-22(포인터 타입 중첩 컴파일 시간 지수). tars-agent TODO에 임베딩
스택 요구를 적음(커밋, push 안 함).

## 앞서 끝낸 일: findings O-17(사용자: "continue")

16777215바이트를 넘는 소스는 `Tokenizer.tokenize` 시작에서 오류(`MaxSrcLen`, 토큰 시작 위치 24비트). 한계 표
`project_compiler_limits.md`에 줄을 더했다. 뒤이어 240바이트를 넘는 소스 줄은 오류 표시에서 잘라 보인다(`debug.shownLine`). 리뷰 중 새 발견 N-21(위에서 끝냄).

## 앞서 끝낸 일: findings O-15(사용자: "continue")

함수 값 · 함수 union · trait 호출 뒤에도 반환이 닫힌 error set이면 `chk_err_set`(mode 비트 2, 피연산자는 반환 타입)을 붙인다
(`bc_gen.push_chk_err_set_dyn`, `project_error_sets.md` 끝 절).

## 앞서 끝낸 일: findings O-14(사용자: "continue")

`meta.load`는 메인 소스 폴더 아래만 읽는다(절대 경로 · 위로 나가는 `..` · 밖을 가리키는 링크는 컴파일 오류), `deny_ffi`가 호출을
막는다(`project_meta_load_root.md`).

## 앞서 끝낸 일: findings N-2 · F-273(사용자: "continue")

힙 값을 담은 전역(`isManaged`)은 main 스레드의 것: 주소를 `global_addr` opcode로 얻고, 스레드 id가 0이 아니면 panic 'A
spawned thread cannot use the global ...'(`project_spawn_globals.md`). 실행 시간 검사라 호출 그래프 분석이 없다. 숫자 전역은
전처럼 공유. 버린 안: 컴파일 오류(함수 값 너머를 모름), thread-local, 잠금. 남은 것: 동기화 타입(Mutex 등) 없음.

## 앞서 끝낸 일: findings N-9(사용자: "continue")

span 출력: `to_print_string`의 Slice 갈래가 `Span` · `ConstSpan`도 받아 core 끝의 `to_seq_string`으로 원소를 찍는다(복사할
수 없는 원소는 빌려 읽음). `str(s)`는 `str([]T)`처럼 오류로 둠. Fable 리뷰 반영(NoCopy 원소 회귀). core 줄 번호를 기대하는
테스트가 31개라 core 앞부분의 줄 수를 바꾸지 않았다. 뒤이어 두 겹 임베딩(`get_embedded_sym`이 깊이 찾고 `semaEmbeddedRec`가
수신자를 내려감, Go처럼 가장 얕은 깊이를 고르고 같은 깊이 둘은 모호성 오류)과 `dump_str`의 span(`dump_elem_str`)도
고쳤다(`8957b61d`). 이어서 임베딩 멤버의 힌트 · LSP 완성(`Type.embeddedTypes`를 `suggestMember` · `suggestField` ·
`refs.members`가 씀, `482e1a4d`). 이어서 템플릿 인스턴스의 완성 메서드(`Items.addTypeMembers`, `variant_func`의 detail · kind)와 필드 대입 오타 힌트.
남은 LSP 한계: `#[cond]` 거짓 메서드 · 값 뒤 타입 함수가 목록에 나옴, `Box[int].`은 빈 목록(식이 refs에 없음).

## 앞서 끝낸 일: findings N-14 · N-15(사용자: "continue")

`cunion` case를 참조 너머에서 읽고(`semaAccessFieldName`이 참조를 한 번 풂), case 대입은 값 · 참조 모두 offset 0
`set_field`(C처럼 앞자리만 씀). 임베딩 멤버의 메서드는 참조 너머에서도 찾고(`semaCallExpr`), 임베딩 필드 대입은 멤버로
`semaField` 후 `semaAssignToAccessStmt`를 되풀이. 남긴 것: 두 겹 임베딩의 안쪽 멤버(`h.a`, 전부터 읽기도 안 됨).
Fable 리뷰 반영: 빌림 payload case는 선언 오류(깨지는 변경), 구조체 case 필드 대입 panic 고침, 임베딩 오류 문구 고침.
테스트 `types/cunion_ref` · `cunion_case_assign_type_error` · `cunion_borrow_case_error` · `type_embedding_ref`.

## 앞서 끝낸 일: findings N-20(사용자: "continue from you suggestion")

결정 `project_alias_exclusivity.md` 끝 절 "리터럴 너머 빌림의 남은 꼴과 `scope` 호출 중 참조 교체". `tempSlot` ·
`lentTempSlot` · `tempRoot`가 리터럴의 인덱스(상수가 아니면 전체) · 옵션 풀기(변환 포함) · 수신자 · 빌림 필드 너머 `&p` ·
`scope` 값 사슬을 따라 표시, 갈래 값 필드 · 수신자는 컴파일 오류. `scope` 매개변수 인자는 가는 길의 참조를 모두 호출 동안
표시(`markArg`, 함수 값 호출 포함). 보수적: 결과를 담지 않아도, 참조를 든 객체의 배타 빌림도 panic(문서화). Fable 리뷰
반영.

## 앞서 끝낸 일: findings N-19(사용자: HANDOFF "continue")

결정 `project_alias_exclusivity.md` 끝 절 "임시 값 필드 인자와 호출 결과 `^` 변환". 리터럴 필드 인자(`usem(W{p=&m.*}.p)`)를
`tempFieldSlot`으로 표시, `^`→`&` 변환의 호출 결과를 문장 동안 숨은 지역에 담아 누수 고침(지역에 담으면 'shorter
lifetime' 오류), `clearWrapped`로 `pick(W{...})` 오탐 고침. `seq3`은 N-16 규칙대로라 오탐 아님. Fable 리뷰 반영(숨은 지역 안
builtin `scope` 호출 컴파일러 panic, 빌림 필드 너머 읽기 `W{p=&m.*}.p.xs`가 원본을 놓던 기존 버그). 남은 기존 구멍은 findings
N-20(끝).

## 앞서 끝낸 일: findings N-18(사용자: "건전성 구멍 N-18")

결정 `project_alias_exclusivity.md` 끝 절 "값 인자에 감싼 빌림". `sema_alias.wrappedPlaces`가 값 인자 안 `&p` · `^` 변환 ·
`scope` 호출 자리를 호출 동안 표시. 값 안 앞선 호출 뒤 `^` 읽기 · 갈래 식 값 인자는 컴파일 오류. Fable 리뷰 반영. 남은
것은 N-19로 끝냈다.

## 앞서 끝낸 일: findings N-13 · N-17(사용자: "N-13 진행해", 뒤 인자 엄격함 "추천대로 승인")

결정 `project_alias_exclusivity.md` 끝 절. `&n.next.?`(`?^N`)를 코드 생성하고(`genAddressOf2` `unwrap_nz`), 실행 시간
표시가 `.?`를 지나 옵션 자리 · 전역까지 보게, `?fn` 같은 소유 안 하는 zero union 옵션 대입도 검사. 곁에 기존 구멍
N-17(`^M`→`&M` 암묵 변환 `bitcast`를 표시가 몰랐음) 고침. Fable 리뷰 반영. 남은 기존 구멍 findings N-18(빌림을 감싼 값
인자의 호출 동안 표시).

## 앞서 끝낸 일: findings N-16 뒤쪽 호출 · 바깥 `?&T` 지역(사용자: HANDOFF "continue")

결정 `project_alias_exclusivity.md` 끝 절 "같은 문장 뒤쪽 호출 · 바깥 `?&T` 지역". `scope` 호출을 `CreatedBorrow{call_only}`로
적어 `r, k := first_of(&h), grow(h2)`를 거절, 호출 인자 안의 빌림(`scope` 호출 · 갈래 값 · 구조체 안 `&p`)을 뒤 인자가
바꿀 수 있으면 오류(`laterIn`), `?&T` · 구조체 · 갈래 값으로 바깥 지역에 담기면 오류(`sourceLocals`, `alias_branch_srcs`).
곁에 갈래 사이 `later` 오탐(기존) 고침(`saveSiblingLater`). Fable 리뷰 두 번 반영(회귀 둘: `branch_result` AND,
`?else` 옵션 식이 지역에 담은 빌림). 깨지는 변경: 뒤 인자가 스크립트 호출이면 자리를 안 바꿔도 오류(`cmp(first(&h),
first(&h2))`, 사용자에게 알림). 저장소 `.cy` 1491개 컴파일 결과 바뀜은 새 테스트뿐. 남은 것: `!else |e|:` 블록 결과 인자,
`ident(if ...)` 오탐(기존), 조건 안 갈래 값 과포함 오탐.

## 앞서 끝낸 일: findings N-16 호출자 쪽(사용자: "N-16 호출자 쪽")

`^` 빌림 인자(`first(p)`, `hr &^H`) · builtin 원소(`&hs[0]`, 지역 · 상수 인덱스) · `if` 식 · `?else` 갈래의 `scope` 호출
(`noteBranchValue`) · `if`/`while` 캡처(`holdCapture`, 본문 끝까지)를 표시. 호출이 돌려준 `^`(`first(href(&w))`)는 컴파일
오류. 결정 `project_alias_exclusivity.md` 끝 절, unreleased 절. Fable 리뷰 반영(바깥 문장 머리의 `alias_created`를 보던 것 →
`Chunk.alias_stmt_created`, 사용자 함수 두 번 평가 → `builtinIndex`). 저장소 `.cy` 컴파일 결과 바뀜 0, verify 16단계 통과.
남은 것(findings N-16 행): trait 객체 수신자, callee 지역 필드 · 옵션 · `for` 바인딩(i2 · i15 · i11 · i17), 같은 문장 뒤쪽
호출(`r, k := first(&h), grow(h2)`, 기존), 바깥 `?&T` 지역에 담음(`out = r`, 기존), 상수 아닌 인덱스는 오류.
재현은 scratchpad `review2/` · `review3/`(세션 끝나면 사라짐).

## 앞서 끝낸 일: JS · Node · numpy 대비 API 빈틈 1순위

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
