# HANDOFF (2027-01-01): 0.5.18 릴리스 뒤, 백엔드 모듈(`redis` · DB · `sqlite` · 풀)과 엄격한 디코드, 등록부 버그 수정

진행 중인 일과 다음 할 일만 적는다. 그 밖의 내용은 다음 문서에 있다.

- 끝난 항목의 원문: `docs/history/handoff-archive-2026-12.md`(절 "2026-12-28 HANDOFF 정리 때 옮긴 항목"에 2026-12-21 ~
  28의 끝낸 일 · 성능 작업 · 빌림 마감, 맨 끝 절 "2026-12-29 HANDOFF 정리 때 옮긴 항목"에 2026-12-28의 버그 묶음)
- 작업 방식 · 릴리스 · 테스트 요령 · 구현 함정: `docs/dev-notes.md`
- 결정: `docs/decisions/INDEX.md`
- 발견 이슈: `docs/study/10-findings-register.md`(6절에 N-1 ~ N-303, 머리에 열린 항목 현황, '빌림의 열린 구멍' 절)

## 목표

Cyber fork를 Python · Perl · Shell을 대신하는 스크립트 CLI로 다듬는다. 백엔드는 MIR을 거치는 바이트코드 VM 하나다. 트리
경로는 2026-12-20에 지웠다.

## 현재 브랜치

`master`. 2026-12-30 밤샘 작업 위에 `numeric` 머지와 다른 기기의 고침(N-285, N-290, 세션의 `main` N-286 · N-287), N-281
후속(`12d34323`)과 N-283(`70441ab3`), `numeric`의 `take`와 `int` · `f32` 원소, 정수의 음수 거듭제곱(N-291)을 합쳐
`task verify`를 돌리고 push했다.
버그 수정은 워크트리 없이 master에서 바로 한다. 릴리스 run이 도는 동안에는 master push가 그 run을 취소하므로(`concurrency: latest`) 릴리스가 끝난 뒤에
push한다. 최근 릴리스는 0.5.18이다(2026-12-30, 태그 `91499938`, `build-1061-9149993`, Latest,
Homebrew `soomtong/tap/cyber`). 기록은
`project_fork_release_ci.md` 끝에 있다. 그 뒤 변경은 `docs/releases/unreleased.md`에 모은다. push는 지시가 있을 때만
한다.

## 현재 상태

- Redis 클라이언트 `redis` 모듈(2026-12-31, 사용자 지시 "redis 지원, RESP3도"): 백엔드 용도 2단계.
  `src/std/redis.cy`(`net` 위 Cyber 코드), 시험 `modules/redis_client.cy`(스크립트대로 답하는 가짜 서버, 스레드 묶음),
  결정 `docs/decisions/project_redis.md`(7개 클라이언트 비교 포함), 매뉴얼 "Redis" 절, `docs/std/redis.md`. `HELLO 3`으로
  RESP3, 비밀번호 · 권한이 아닌 오류면 RESP2로 내려감. 실제 redis-server 8로 두 프로토콜 · Pub/Sub · 비밀번호 · Unix
  소켓 · 재연결 · 시간 제한 · ACL `-multi`를 확인했다. Fable 리뷰와 보안 리뷰의 지적(응답 전체 마감, bulk 상한, `HELLO` ·
  `RESET` 등 거절, `MULTI` 먼저, 구독자 `next_message`가 timeout에 끊기던 것 등)을 반영했다. origin에 들어갔다.
  - 연결 풀과 자동 재연결(사용자: "HTTP 서버와 함께 쓰는 전제라 필요"): `redis.pool(url, opts)` · `pool.get()`
    (빌린 `Client`가 스코프 끝에 돌아감, FIFO 대기, 상태를 바꾼 연결은 닫음, 다른 스레드로 보내면 빈 풀),
    `Options.reconnect`(다음 명령이 다시 연결 · 재구독, `WATCH` · `MULTI` · `SELECT` 뒤 끊김은 `error.Closed`),
    쉰 연결 probe용 `net.Conn.try_read`. 결정은 `project_redis.md`의 "풀과 재연결". Fable 리뷰 두 번(취소된 fiber의
    응답이 다음 차용자에게 가던 것, 트랜잭션 안 `AUTH` · `SELECT`가 풀로 새던 것 등)을 반영했다. `http_server.serve` ·
    `serve_parallel`과 실제 redis-server로 확인했다.
  - 그 뒤(사용자: "좋은 후보, 추가해 주세요"): 풀 대기를 `FutureResolver` 깨우기로(빈 `Waiters{}`를 돌려주는
    `@send`), `call(args, timeout)` · `blpop` · `brpop`, `set(key, bytes, opts)`, 예제 `examples/api_cache.cy`(Redis 캐시 ·
    레이트 리밋 게이트웨이). 예제의 마찰로 `net.Conn.peer()` · `http_server.Request.remote`를 더하고, 매뉴얼 "HTTP server"
    절에 nginx `upstream`과 systemd 템플릿을 넣었다. Fable 리뷰(예제의 SSRF · panic, `::ffff:` 주소)를 반영했다.
  - 다음 후보: Redis 장애 동안 건너뛰는 회로 차단기 예(DB 클라이언트는 아래 "백엔드 서버" 항목에서 끝남), 프로세스 한 개의 처리량 측정(`wrk` · `oha`). TLS · Cluster · Sentinel은 범위 밖으로 두었다.
  - Debug 빌드에서 `use redis`의 컴파일이 약 9초다(`coap` 3초). 절반이 Debug 할당기의 스택 수집이라 Debug 특유다.
    ReleaseSafe 시간은 재지 않았다.

- 이름 붙인 인자를 계획에서 뺐다(2026-12-31, 사용자: "스크립트 정도는 괜찮지 않을까", `0d6c89d5`). 옵션 struct
  관용구로 대신하고, `f(b: 1)` · `f(b=1)` · `spawn f(b: 1)` · 컴파일 시간 호출이 같은 안내 문구를 낸다.
  `project_planned_features.md` 끝 절. tars-agent TODO에 다음 빌드 때 고칠 줄을 적었다(`9f166b3`). origin에 들어갔다.

- 2026-12-28 ~ 29에 등록부의 버그를 차례로 고쳤다. 모두 push했다. 원인과 고침은 등록부 6절의 각 행, 사용자 영향은
  `docs/releases/unreleased.md`에 있다. 2026-12-28의 목록은 history 맨 끝 절에 옮겼다.
  - 2026-12-30(밤샘, 사용자 지시 "버그 결함 목록을 검토하고 계속 수정"): N-274(컴파일 시간 오버로드 호출의 인자를 한 번만
    평가), N-197 · N-199 · N-200(멤버 템플릿 별칭, 죽은 코드), N-278(자기 참조 템플릿 별칭이 크래시 대신 오류),
    N-282(`h(-x)`가 `float` 후보를 고름, 깨지는 변경: `p(-x)`도 모호), N-276(`EvalStr` 오버로드 인자 double free),
    N-280(`const T type = int` Debug panic, 타입 선언보다 앞선 typed const), N-281(컴파일 시간 `i16` · `r16` · `error` ·
    `symbol` 필드 struct, `meta.log`의 폭별 출력), N-283(컴파일 시간 `?T` 타깃의 수 리터럴과 `?T` 비교, 런타임 `?f32`
    소수 리터럴). N-277은 시도한 수정을 되돌리고 열어 두었다(행에 이유). 새로 등록해 열린 것: N-275, N-279.
  - 2026-12-30(다른 기기, origin에서 받음): N-285(빈 `numeric` 배열의 끝나지 않는 커널), N-290(x86_64의 `-nan` 출력),
    N-286 · N-287(세션에서 `main` 함수가 든 입력 뒤의 입력과 `main` 결과). 그 리뷰가 등록한 N-288(세션)은 열려 있다. N-289는 destructure import와 함께 고쳤다.
  - 2026-12-29: N-250 ~ N-254(값을 되돌리는 자리 · 이동한 멤버), N-125 · N-258 · N-259(시작 안 된 `Thread`, 네트워크
    서버에서도 나옴), N-257(소켓 cleanup, 네트워크 세션), N-260(`@deinit`만 있고 `@copy`가 없는 타입은 `NoCopy`. 깨지는 변경, core
    타입만 예외. N-255 · N-256도 이것으로 닫힘), N-261(임시값의 필드 · 페이로드 · 고정 배열 원소에 쓰기 거절),
    N-262(페이로드 없는 enum · `cunion` · error set의 hook 거절), N-264(메모리 없는 페이로드의 choice hook과 choice의
    `@copy`), N-263(`sink x !int` 파싱), N-265(람다의 `sink` 파라미터, 깨지는 변경), N-266(람다의 `Func` 파라미터 panic),
    N-244(`if` 식 · 괄호 친 리터럴 인자의 오버로드 리터럴 순서와 모호성 검사, 깨지는 변경), N-272(컴파일 시간 호출의
    모호성 검사, 깨지는 변경)
- 다음 순서(사용자 지시, 2026-12-31): 문서를 정리한 뒤 남은 버그를 심각도 순으로 고친다. 사용자에게 따로 묻지 말고
  서브에이전트와 상의해 최선으로 정한다(사용자는 기록을 본다). 조용한 오답 N-304부터 시작했다.
  버그 수정 커밋이 생길 때마다 origin에 push한다(사용자 지시, 2026-12-31). 그 전에 origin을 받아 rebase한다.
  끝낸 것: N-304(`f4aed5e5` · `d12072b4`), N-81(`9666eeef`), N-80(`21967c4a`, 연산자 왼쪽의 전역 `str`을 먼저 읽음.
  메서드 수신자 규칙과 갈리는 것은 `project_eval_order.md` 끝 절), N-275(컴파일 시간 오버로드의 넓은 인자 한 번 평가).
  N-275 리뷰에서 N-310 ~ N-313 등록(조용한 오답 N-312).
  N-312(템플릿 섞인 오버로드의 리터럴 라운드, 깨지는 변경: `numeric`의 `(7 / 2) + a`가 `4.0`)도 끝냈다.
  N-311(ct 템플릿 불일치 누수, 값 수신자 템플릿 메서드의 이중 해제)도 끝냈다. 리뷰에서 N-314 · N-315 등록. N-310(괄호 친 호출 · 호출을 품은 식 인자의 런타임 모호성 검사)도 끝냈고 N-316 등록. N-316(ct 단항 `-` 넓힘)도 끝냈고 N-317 등록. 다음 새 번호 N-366. N-325는 함수 쪽 반환 요약(`Func.scope_inner`)으로 고쳤다. 리뷰에서 N-326(벡터 필드), N-327(span 값 루프), N-328(가지 span), N-329(가지 span 지역 변수 오탐) 등록. N-326 ~ N-329 고침. N-325 Fable 리뷰에서 N-330(호출 결과 합성) · N-331(trait 간선) · N-332(루프 · switch keep) · N-333(타입 규칙 str 오탐) · N-334(원소 필드 리스트 루프) 등록. N-330 ~ N-335 고침. Fable 리뷰(N-327 ~ N-334) 반영, N-330 · N-335 리뷰 대기. 심각도 순으로 해제된 메모리 항목(N-227 · N-232 ~ N-234 · N-239 ~ N-242)을 먼저 본다. N-241 고침, 두 리뷰에서 N-336 ~ N-352 등록. 고침: N-337 · N-339 · N-341 · N-342 · N-344 ~ N-349, N-353(두 차례 Fable 리뷰 · 보안 리뷰 반영, 리뷰가 N-354(배타 원소 인자) · N-355(scope 결과 switch) 등록). N-220 고침(`docs/decisions/project_branch_marks.md` 안 B: 문장 앞 `_branch` 지역의 필드, `guardRange`, Fable 리뷰 · 보안 리뷰 반영, `de2eb008`). N-234(호출 인자) · N-336(`scope` 인자)도 같은 태그로 고쳤다(`markBranchArg`: 원소 단위, 배타 인자 뒤, 뒤 인자가 호출하면 오류, `e523e8f2`). 리뷰가 N-356(`?else` 값 쪽 · 리터럴 안 가지 등) 등록. 루프(N-338) · `switch` 캡처(N-340) 소비처, N-356(`?else` · `!else` 양쪽, 리터럴 인자), N-355(`scope` 결과 `switch`), N-354(배타 원소 인자의 바깥 원소 표시)도 고쳤다(`ffc78211`까지 push). 리뷰가 N-357 · N-358 등록. N-357 고침(struct 빌림 가지, 중첩 · 지역 · trait 꼴 포함). N-356 리뷰의 회귀 둘 고침: `scope` 인자를 다른 `&&` 인자에 저장하는 호출의 표시(`AliasPending.lend_t`), 같은 문장이 빌림의 루트 지역(필드 · unwrap · 원소 포함)을 바꾸면 컴파일 오류(`rootWritten`, `ir.writeRoot`). 리뷰의 열린 구멍은 N-359 ~ N-363으로 등록(`a084e796`까지 push). N-358 ~ N-361 · N-363 고침, N-362는 중간 표시가 필요해 열어 둠. 그 Fable 리뷰(R1 ~ R3, H1 ~ H4)도 반영해 `2c87cad6`까지 push. 그 수정의 Fable 리뷰(F1 ~ F5)와 보안 리뷰 지적을 반영해 `390039b6`까지 push(N-364 등록 · 고침: 빌림 커서 `cur = &cur.kids[0]`은 이제 컴파일 오류). 그 뒤 두 차례 Fable 리뷰(rev365 · rev366)와 보안 리뷰를 반영하고 N-350 · N-351(참조 필드 · 람다가 잡은 참조의 `scope` 수신자, `unsubstPlace`)을 고쳐 `af28345a`까지 push. N-365(인자의 옵션 · case 필드 빌림을 돌려주는 `scope` 호출)는 반환 요약 `Func.scope`(`ScopeSummary`: `case_ref` · `case_inner` · `case_param`)로 닫아 `583eeda4`까지 push. rev367 리뷰 1 · 2 · 3번도 같은 커밋. rev368 리뷰(새 구멍 · 과잉 거부)와 보안 리뷰를 `add46a1c`에 반영(`case_param_ref`, 관리 payload 빌림, 가지 리터럴 필드 읽기). N-362(리터럴 뒤 필드)는 `BranchLocal.end_calls`와 `ir.Buffer.code_call_count`로 닫아 `99f647cf`까지 push. 남은 과잉 거부: 리터럴로 초기화한 지역 옵션(`unw3(oc)`), trait 구현 합침(`via(&a)`). 그 뒤 보안 리뷰 반영(`be243b48`), N-232(빌림만 담는 옵션 · choice payload 칸 빌림, `checkPayloadSlotBorrow`) 닫음(`8a48f8b6`, `d451ad31`). rev369 리뷰(plain payload 배타 빌림 구멍, 값 수신자 · builtin 뒤 필드 회귀)와 보안 리뷰 두 차례를 `8d185d70` · `a7496e34`에 반영. N-227은 이미 닫혀 회귀 테스트만 더함(`6b976e26`). N-233 닫음: 벡터 원소의 case payload capture가 원소 메모리를 런타임 표시(`vectorCasePlace` · `addControlMark`), 리터럴 임시값 span 필드는 `literalTempRoot`로 오류(`13dded5a`까지 push, 처음의 배타 span 방식은 rev370 리뷰로 되돌림). 그 뒤 case 제어식의 `|&x|` capture는 출처와 상관없이 제어식 메모리를 표시(`c7b1f69b`), N-240 맵 값 꼴 닫음(`c812ad4e`). 2027-01-01 ~ 02: N-366(capture 밖 벡터 원소 payload 빌림, `vectorElemPlace` · `BorrowedPlace.vec`), N-352 · N-242 닫음, N-239(plain 안쪽 리스트 버퍼: `check_free` · `plainSliceOfPlace` · `holdPlainElems`, 리뷰 rev374 · rev375 후속: span · `scope` 결과 · 빌림 지역 · 계산 색인 · 루프 변형 · `holdScopeResult`), N-367(`scope` 호출에 빌려 준 벡터 소유자 표시, `collectVectorOwners`), N-369(관리 원소 안쪽 리스트 span 지역의 버퍼 헤더 표시, `check_header`) 닫음. 모두 `ac0254d6`까지 push. 2027-01-02: rev376 ~ rev379 리뷰와 보안 리뷰를 반영해 `scope` 결과를 담은 지역이 값의 빌림을 직접 표시(`holdScopeResult` · `valueRanges` · `scopeResultCalls`, 타입이 안쪽 리스트를 다 말하지 못하면 모든 빌림), 그로써 N-343(과잉 거부, 오류 시험 11개가 pass로) 닫음. N-370(리뷰 rev377이 찾은 남은 꼴) 전부 닫음: 자기 재대입의 정적 구멍(`r = idi(r)` 뒤 `xs = {}`가 통과, `derivesFromLocal`), `&&` 인자 옆 `scope` 결과(`ArgBorrow.scope_inner`), 빌림 벡터, 빌림을 가진 값을 빌려 준 호출. 안쪽 리스트를 가리킬 수 있는 `&Dyn[T]`를 지역에 담으면 오류(표시 불가, `dynInInner`). `499ae152`까지 push. 2027-01-02 오후: N-209(벡터 리터럴 원소 타입 검사), N-83(pinned 클로저가 잡은 함수 포인터 상자), N-65(지역 정리 중 cancel된 `return` 값, `_ret` 숨은 지역 · `cancel_pad_ret`, pad 안 지역은 pad 끝에 치움) 닫음. N-69 · N-71 · N-137 · N-138은 현재 빌드에서 재현되지 않아 닫음. rev380 리뷰 반영: 매개변수 자체를 빌려 준 `scope` 호출은 원소로 보지 않음(`isParamLocal`), 본문이 다시 묶은 매개변수는 지역 빌림(N-371, `keptParam`, 빌림을 담는 `&&B`는 늘 지역 빌림). N-372(인자로 바로 넘긴 안쪽 리스트 빌림): 지역 빌림 뒤 평범한 리스트(`plainElemSlice` · `addPlainLentRanges`), 배타 · 이름 없는 리스트는 자리 비교, trait 올림 · 빌림 벡터의 빌림 · span 루프, 바깥 호출 인자(flush 뒤 `outer` 재계산), 순서 때문에 표시할 수 없으면 컴파일 오류(`needsMarks`). 새로 연 것: N-373(빌림을 담은 반환값의 cancel 누수, 낮음). 모두 `4d552219`까지 push. Fable은 한도로 2027-01-03 15시까지 못 써서 rev383 리뷰는 Opus로 받았다. N-368도 닫혔다(`abe4904a`). 2027-01-02 저녁: N-372 닫음(가지 식 인자의 `scope` 결과 `f0d5e14b`, 표시할 수 없는 mark는 오류 · 빌려 준 값의 벡터 · 옵션 안 빌림은 `unmarkable` `4f5bda17`, 가지 값이 지역 빌림 뒤 plain list를 빌리는 꼴 `35a50a01` · `a0ad07ba`: `walkBranchPlain`). 보안 리뷰 지적은 모두 반영. N-374 닫음: `s.start` 인자 literal 안에서 지역이라면 런타임 표시가 필요했을 빌림(리스트 원소 · 참조 뒤 자리 · 표시를 쥔 지역)은 컴파일 오류(`keepFiberBorrows` · `checkFiberHolds`, 깨지는 변경). N-373 닫음(borrow_only 반환값도 `_ret`, `destructAllBut`). Opus 리뷰 rev384(구멍 3 · 회귀 2 · 문구 1)를 `0f61672c` · `7679d887`에 모두 반영. 다음: Fable이 돌아오면(2027-01-03 15시 뒤) 4d552219 이후 수정을 다시 리뷰, 그 뒤 ct 오버로드(N-277 · N-273 · N-317). 다음 새 번호 N-375. 참고: Debug 빌드로 `examples/data/domain_test.cy` 컴파일이 약 50초라 도메인 예제 점검은 ReleaseSafe(`zig build cli -Doptimize=ReleaseSafe -p <scratch>`)로 돌린다. core.cy 줄이 바뀌면 시험 trace의 `--core:N:` 줄 번호를 difflib로 다시 맞춘다(커밋된 core.cy와 작업본의 같은 줄 대응).
  N-223 1 · 2단계 · N-136(빌림을 돌려주는 호출 인자와 빌림 자리의 인덱스 · 키를 제 차례에)도 끝냈다. 리뷰에서 N-318
  (`&inner(&ys[k + 0][0]).*`를 잡은 지역 변수의 표시 누락, use-after-free) 등록.
  N-318, N-313(진단 문구)도 끝냈다. 리뷰에서 N-319(`if` 식 빌림의 인덱스, use-after-free) 등록.
  N-319(가지 빌림의 계산 인덱스는 컴파일 오류), N-320(리스트 값 가지를 인덱싱 · `for`)도 끝냈다. 리뷰에서
  N-321(`scope` 호출이 준 리스트의 원소 버퍼 표시 누락, use-after-free) · N-322(조건 안 `?.`의 거짓 양성) 등록.
  N-321(표시할 수 없는 호출 결과 리스트는 오류), N-322(조건 안 빌림의 거짓 양성)도 끝냈다. 2차 리뷰에서
  N-323(span을 돌려주는 호출) · N-324(호출 결과를 도는 `for`) 등록, 둘 다 use-after-free.
  N-324(호출 결과 · 계산 인덱스를 도는 `for`의 버퍼 표시)도 끝냈다.
  N-323(안쪽 리스트의 span을 돌려주는 호출은 오류)도 끝냈다. 보안 리뷰에서 N-325(`scope` 호출이 안쪽 리스트를
  돌려줄 때의 표시 누락, 설계 필요) 등록.
  다음: N-277 · N-273 · N-317(설계는
  `docs/decisions/project_ct_overload_static_types.md`, 미구현).
  `task verify`는 N-323(`d8a4df7e`)까지 18단계 모두 통과(2027-01-01, 17단계는 디스크 부족으로 실패해 공간을 비우고
  다시 돌려 통과).
- 앞의 순서(사용자 지시, 2026-12-30): 배열 모듈 `numeric`이 0.5.18로 나갔다. origin을 받아 버그 수정을 이어 간다.
  새 번호는 그때 N-310부터였다(wasm32의 4 GiB 넘는 리스트는 번호가 겹쳐 N-284로 옮겼다).
- 네트워크(HTTP/1.1 서버, CoAP, CBOR)는 다른 기기의 세션이 했다. 8단계 게이트웨이 예제(`examples/sensor_gateway.cy`)까지
  계획을 모두 마쳐 master에 들어왔다(2026-12-29 `53f0c1f2`, 아래 "사용자 결정 대기"의 네트워크 항목). 그 세션이 등록한
  버그는 그 세션이 처리한다.
- 일하는 방식(사용자 지시, 2026-12-28): 빌림 표시를 넓히는 고침은 리뷰마다 후속 구멍이 나왔다. 사용자가 "고치는 것보다
  생기는 이슈가 많다"며 중요도와 고치기 난이도로 골라 몇 건씩 착수하고, 한 건마다 멈춰 보고하라고 했다. 서브에이전트를
  적극 쓴다(원인 조사, Fable 리뷰).
- 언어 서버 보강(2026-12-30, 이 Windows PC): Windows 편집기 확인, 타입 정의 · 구현 · 선택 넓히기 · 모듈 링크 · 범위 토큰,
  증분 동기화 · 취소 · 파일 감시, Windows의 검사 대기, VS Code 확장 0.2.0. 설계 문서 21절과 `unreleased.md` '언어 서버' 절에
  있다. destructure import(`use { a, b } from 'mod'`)도 확인했다: 경로 링크(여러 줄)와 중괄호 안 완성을 더했고 나머지는
  맞았다. 이름을 찾지 못한 `use`(`use q = os.nope`, 중괄호의 항목)와 실패한 함수 시그니처 · 상수는 본문 검사를 막지
  않는다(설계 문서 21절 '실패한 함수와 상수를 빼고 본문 검사'). 타입 · 전역 · hook의 실패는 여전히 막는다. cyber.nvim에 새 메서드가 필요한
  설정은 없다(기본 LSP 키로 동작). 본문 검사는 `f3dcdf93`으로 push했다. 그 뒤 'error.Unexpected' 진단과 `?.` 뒤 완성을 고쳤다
  (2026-12-31, macOS). Windows PC에는 `task`와 Python이 없어 `zig build <step> -Doptimize=Debug`로 돌렸다.
- tars-agent는 0.5.18(`f176b1e`), cyber.nvim은 `min_lsp_version` 0.5.17(`e5e2b77`)이다. 0.5.18에는 새 문법과 언어 서버
  기능이 없어 cyber.nvim에 옮길 것이 없다.

## 다음 할 일

최적화(JIT 앞의 VM 1 ~ 3단계)가 만든 것으로 알려진 버그는 남아 있지 않다. 최적화를 리뷰하다가 찾은 N-211 ~ N-224는 모두
전부터 있던 것이고, 사용자가 2026-12-25에 남은 것을 다음 세션으로 넘겼다. 다음 순서로 본다.

1. 해제된 메모리를 읽는 것: 등록부 '빌림의 열린 구멍' 절의 남은 항목들(N-227, N-232, N-233, N-234, N-239 ~ N-242). 빌림
   표시 장치를 넓히는 고침은 리뷰마다 후속 구멍이 나왔다. 사용자가 2026-12-28에 "고치는 것보다 생기는 이슈가 많다"며
   중요도와 난이도로 골라 착수하라고 했다. 남은 것은 대부분 표시 장치를 넓히거나 설계가 부딪치는 것이다(N-227, N-239,
   N-241, N-220).
2. 조용히 틀리는 것: N-304(전역 `const`를 가린 지역 변수), N-80 · N-81 · N-136 · N-223(평가 순서), N-275(N-274의 남은 형태: 더 큰 인자 안의 호출과 템플릿 후보),
   N-277(컴파일 시간 `if` 식 인자가 런타임과 다른 후보, 설계 필요), N-273(top-level `const`의 모호성 검사가 다른 곳의
   사용에 따라 달라진다), N-282의 남은 형태(행 끝).
3. 맞는 프로그램이 panic하거나 거부되는 것: N-220, N-294의 남은 꼴(상수 구조체 필드 · 배열 원소의 함수).
4. 오류 문구와 세션: N-296(컴파일 시간 오류 문구의 내부 이름), N-209(타입 오류 대신 'Internal error'), N-210(다시 선언한 타입이 실패하면 앞 타입이 사라짐),
   N-288(같은 꼴의 함수 · `main`). N-286을 고친 다른 기기의 세션이 등록했다. 손대기 전에 그쪽이 맡는지 사용자에게 묻는다.

- [ ] 리뷰가 보고만 하고 등록하지 않은 것(전부터 있음, N-262 · N-264 리뷰): 페이로드 없는 enum · `cunion`의 `@clone` ·
  `@send`가 컴파일되지만 돌지 않는다. enum에 사용자 `==`를 두면 무시된다. 값을 받는 `==`(`fn (&R) ==(o R)`)는 `NoCopy`
  오른쪽 피연산자를 옮기고, `with Copyable`에 `@deinit`만 둔 타입은 조용히 `NoCopy`가 된다(N-262 행 끝의 메모).
  N-번호로 등록할지 본다.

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
  `docs/study/10-findings-register.md`의 '빌림의 열린 구멍' 절에 있다.
  - 남은 것은 벡터 · 맵 안의 관리형 slice를 빌려 준 `scope` 호출(N-240), `scope` 결과를 바로 인자로 넘기거나
    전역 참조를 인자로 준 것(N-241, 2027-01-01 고침), 지역 변수가 아닌 `str` 키의 맵 안 slice 원소 빌림(N-242), 평범한 데이터 원소를
    빌린 채 빌림으로 안쪽 slice를 바꾸는 것(N-239)에 남은 꼴이다.
  - 닫을 때는 `src/test/memory`에 시험을 넣고(`behavior_test.zig`에 등록), 등록부의 표와 행,
    `docs/releases/unreleased.md`를 고친다.
- [ ] 문서와 주석을 다듬다가 찾은 버그를 고친다(2026-12-24, 코드는 손대지 않음). 원인과 재현은 등록부 6절의 각 행에
  있다.
  - 모두 고쳤다(N-193 · N-194 · N-197 ~ N-200, 2026-12-30). 다음 HANDOFF 정리 때 뺀다.
- [x] N-186 · N-188(2026-12-31, `39385c58`): 컴파일 시간 매개변수 오버로드에 평가할 수 없는 인자(지역 변수, 람다,
  `{x: 1}`)와 템플릿의 타입 매개변수 `T`가 다음 오버로드로 간다. cte가 '평가할 수 없음' 보고에 표시(`Compiler.ct_unevaluable`)를
  남기고 `evalCtArg`는 인자 안의 표시된 보고만 지운다. 처음의 '모든 오류를 지우기'는 Fable 리뷰가 두 회귀(원인 없는 'earlier
  error', 상수식 실패가 런타임 panic)를 찾아 바꿨다. N-186의 남은 꼴(불린 함수 본문 안의 평가 불가)은 행 끝에 있다.
  N-187은 2026-12-30에 이미 고쳐져 있었다. N-292(제네릭 안의 `f(T, 3)`)도 같은 고침으로 닫혔다.
- [ ] N-304 ~ N-309(2026-12-31 등록, 전부터 있음): N-304(전역 `const`를 가린 지역 변수를 컴파일 시간 인자가 `const`로 읽는
  조용한 오답)가 가장 무겁다. N-305(`{x: 1}`이 `str` 판에서 오류), N-306(람다 안 람다가 두 단계 위 지역 변수를 못 잡음),
  N-307(식 안의 타입 매개변수 · 맞는 판이 없을 때의 문구), N-308(컴파일 시간 추론의 `Box[EvalStr]`), N-309(컴파일 시간 호출의
  slice 인자). 재현은 `docs/study/repro/n30[4-9]_*.cy`.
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
  클로저의 함수 포인터 사본(N-83).
- [ ] 후보(미재현, N-100 리뷰): `callFunc`가 `ensureTotalStackCapacity` → `growStackPrecise`를 부르면 pc가
  `unreachable`에 닿을 수 있다.

## 사용자 결정 대기

- [ ] std 보강(Node · Bun에서 가져올 API, 2026-12-31 사용자: "계획 문서만 작성해 다른 세션에서 진행할게"): 계획
  `docs/specs/2026-12-31-std-node-bun-plan.md`. 1단계(작은 것 10개)와 2단계(중간 9개)를 항목마다 커밋하며 진행한다.
  2027-01-01: 3.2 `os.which`를 마쳤다(`os.cmd`가 `os.set_env`로 바꾼 `PATH`를 못 보던 버그, Windows에서 현재 디렉터리를
  먼저 보던 동작도 고침). 3.1 `.env`(`os.load_env_file` · `os.parse_env`, `project_dotenv.md`)도 마쳤다. Windows PC에서
  `modules/os_cmd.cy`의 `run_windows()`와 `modules/os_env.cy`를 확인했다(`PATHEXT` 확장자를 소문자로 붙이게 고침). 남은 것:
  tars-agent 동기화(사무실 PC에 저장소 없음). 3.9 `random.uuid7` · `uuid5`도 마쳤다. 3.3 `json` JSONC 옵션 · `parse_lines` ·
  `decode_lines`도 마쳤다. 3.4 `semver`도 마쳤다. 3.5 `term` 확장도 마쳤다. 3.6 `time.every`도 마쳤다. 3.8 `mime` 모듈 · `encoding.escape_html`도 마쳤다. 3.7 `os` 시스템 정보도 마쳤다. 3.10 쿠키 · CSRF도 마쳐 1단계가 끝났다. 4.1 테스트 러너도 마쳤다(`diff` 모듈, `test.run` · `it` · `skip` · `only` · `on_main` · `bench`, `cyber test`, `Future.panic_trace`, verify 19단계). 4.3 `cron`(파싱 · `next` · `wait`, OS 등록은 남김)도 마쳤다. 4.4는 새 `crypto` 모듈로 마쳤다(`seal` · `open`, 서명, argon2id 비밀번호 해시와 비용 한도, `hkdf`). 4.5 DNS도 새 `dns` 모듈로 마쳤다(`mx` · `txt` · `srv` · `cname` · `ns` · `reverse` · `query`, TCP 재질의; Windows 서버 목록 `GetNetworkParams`는 Windows PC에서 확인할 것). 4.6 WebSocket 클라이언트도 새 `websocket` 모듈로 마쳤다(`connect` · `send` · 닫히면 `none`인 `recv` · `ping` · `close`, 자동 pong, 조각 재조립, `max_message`; 한 fiber가 한 연결을 쓰고 읽기 · 쓰기 반쪽 분리는 수요가 보이면). 이어서 백엔드 쪽으로 `http_server` 스트리밍 응답(`Response.stream`) · SSE(`events`, `Stream.event`) · 101 뒤 `takeover`와 서버 쪽 `websocket.upgrade`(Origin 검사, `write_timeout`)도 마쳤다(`project_http_server_stream.md`; 멈출 때 열린 WebSocket을 1001로 닫기도 마쳤다: `Takeover.on_stop`, 2초 안에 답이 없으면 소켓을 닫음). 언어는 `?Func[F]`에 함수 · 람다가 들어가게 고쳤다. `sqlite.Options.wal`과 매뉴얼 Litestream 운영 예도 더했다. DuckDB 모듈은 나중에 검토(안: `#c.bind_lib`로 `libduckdb`를 실행 시점에 연결, 내장하지 않음). 계획 7절 5번 답: `archive` · `xml`은 std 내장, `markdown` · S3는 패키지 시스템 논의 뒤 공식 패키지(2027-01-02). 4.7 PTY는 POSIX 쪽을 마쳤다(`os.Cmd.start_pty` → `os.Pty`, `os_pty.zig`가 직접 fork · exec, `project_os_pty.md`; Linux 실행은 CI로 확인). Windows ConPTY(`os_pty_windows.zig`)도 썼다. Windows PC에서 확인했다(2027-01-02, Ctrl-C 전달 · 종료 코드 전체 고침). 4.2 `archive`도 새 모듈로 마쳤다(`archive.zig`가 형식, `archive.cy`가 풀기 정책: `UnsafePath` · 크기 · 항목 한도, `project_std_archive.md`). 4.8 `xml`도 새 모듈로 마쳤다(순수 Cyber, 선언 있는 DTD는 `error.Dtd`, `project_std_xml.md`). 남은 계획 항목은 패키지 시스템 논의 뒤로 미룬 것(markdown · S3)과 5절. 끝낸 모듈의 남은 작은 일 중 WebSocket 1001 닫기와 `crypto.password_key` · `needs_rehash`(파싱은 Zig `parseStored`를 `password_verify`와 공유)를 마쳤다. `xml.decode(T, src)` · `xml.to(T, &el)`도 마쳤다(필드 이름 규칙, `_text`, private 필드가 있는 타입은 컴파일 오류, `project_std_xml.md` 11). 키 입력도 넣었다(계획 7.7 답: 넣는다; `term.raw` · `Raw.read` · `read_key` · `parse_keys`, 그 위에 `select` · `confirm`, 커널은 `os_keys.zig`로 `os`의 stdin 버퍼를 함께 씀, 신호 핸들러는 `os.Trap`과 하나로, `project_term_keys.md`; Windows PC에서 확인할 것: VT 입력 · 한글 · ESC 대기). 남은 것: `cron` OS 등록(큼)은 나중으로 미뤘다(2027-01-02 사용자). 새 항목(계획 7절 8번 답): 4.10 `log`(마침, `project_std_log.md`) → 4.11 파일 잠금 → 4.12 multipart → 4.15 줄 편집기 → 4.13 YAML → 4.14 큰 정수 · decimal을 std로, SMTP · 템플릿 · INI · 쿠키 저장은 패키지로. verify의 wasm 단계에서 `memory/span_local_managed_pop_panic.cy`가 실패한다(`bitcast` in `show`를 codegen이 못 덮음, `ac0254d68`에서 온 것, 이 작업과 무관; 그 세션에서 볼 것).
  CI `Latest Build`: Windows 링크 실패(`lib_standalone_test`에 `crypt32` 빠짐)를 `0d899c99`에서 고쳤다. macOS에서
  `modules/postgres_tx.cy` 483행 `with_listener(many_server, fair)`가 `error.Exhausted`로 한 번 흔들렸다(부하 탓으로 보임, 재현 안 함).
  순서 · `.env` 자동 읽기 · std와 패키지 경계 등은 계획 7절의 사용자 결정을 기다린다.
  근거는 `project_std_gap_js_numpy.md` 끝 두 절.
- [ ] 네트워크(HTTP/1.1 서버 두 모델, CoAP 클라이언트 · 서버, CBOR): 계획 `docs/specs/2026-12-28-networking-plan.md`.
  0단계는 2026-12-29에 끝났다(소켓 cleanup N-257, `Datagram.host`의 zone, `Future.outcome()`, fiber로 `NoCopy` 옮기기).
  1단계 `http_server.serve`도 끝났다(`docs/decisions/project_http_server.md`). 2단계 `serve_parallel`도 끝났다. 3단계 `net` UDP(멀티캐스트)도 끝났다. Windows PC에서도 전체 테스트가 통과했다(2026-12-29). 4단계 `cbor`도 끝났다(`docs/decisions/project_cbor.md`). 5단계 `coap`의 코덱과 클라이언트도 끝났다(`docs/decisions/project_coap.md`). 6단계 `coap.serve`도 끝났다. 7단계(Observe, Block1)도 끝났다. 8단계 게이트웨이 예제 `examples/sensor_gateway.cy`도 끝나 네트워크 계획을 모두 마쳤다.
- [ ] 백엔드 서버(세 번째 용도, `project_backend_server.md`): 시작 시점, `http` 서버 모듈의 위치, netpoller 시기, DB
  순서
  - DB 클라이언트 계획(`docs/specs/2026-12-31-sql-clients-plan.md`) 0 ~ 6단계를 모두 마치고 push했다: `postgres`,
    `tls`(`src/std/zig_tls/` 사본), `mysql`, 공통 풀 `pool`, 예제 `examples/tasks_api.cy`. 내력은
    `docs/history/handoff-archive-2026-12.md` 맨 끝 절, 결정은 `project_postgres.md` · `project_tls.md` ·
    `project_mysql.md` · `project_pool.md`.
  - 엄격한 디코드 묶음도 마치고 push했다(2026-12-31 ~ 2027-01-01, `94cbfd32`까지): `json.DecodeOptions{strict,
    ignore_unknown}`, `toml.DecodeOptions{ignore_unknown}`(TOML은 타입이 있어 `strict` 없음), `cbor.DecodeOptions{strict,
    ignore_unknown}`, `csv.Options`의 `strict` · `ignore_unknown`, coap `Request.cbor` · `Response.cbor`의 옵션 형태.
    오류 이름 `UnknownField`가 네 모듈에 늘었다. 입력이 고른 키 · 열 · 칸은 64바이트 이하이고 제어 문자 · backtick이
    없을 때만 메시지에 넣는다. 비교와 모듈마다 다른 점(json은 필드 전에 검사, toml은 다 모아 보여 줌)은
    `project_std_json_toon.md` "엄격한 디코드", `project_std_toml.md` · `project_cbor.md` · `project_csv.md` 끝 절.
  - `sqlite` 모듈을 더하고 push했다(2027-01-01, 사용자: "Sqlite 지원하자", `b8f81fb3`까지). 사용자 선택은 amalgamation
    내장과 `postgres` 꼴 API. `lib/sqlite/`에 3.55.0(해시는 `lib/versions.txt`), `build.zig`의 `link_cli_deps`에서
    wasm을 빼고 컴파일, 바인딩은 `src/std/sqlite.zig`(문장 하나를 돌려 결과를 바이트로), API는 `src/std/sqlite.cy`,
    시험 `modules/sqlite.cy`, 결정 `project_sqlite.md`, `docs/std/sqlite.md`, 매뉴얼 "SQLite" 절. 자리표시 `?` · `$1`,
    제 타입에서만 변환, `busy_timeout` 5초 · `foreign_keys` 켬, `transaction`은 `BEGIN IMMEDIATE`, 호출은 스레드를
    막는다. Fable 리뷰(`$0` 오버플로, 실패한 `COMMIT`의 좀비 트랜잭션, 실행 전 검사, cascade를 뺀 변경 수, 풀의
    `:memory:` 거부)와 보안 리뷰(경로의 NUL)를 반영했다. `task verify` 18/18은 rebase 전, rebase 뒤 전체 시험 2444/2444.
  - 남은 후보: MySQL RSA 경로 · 메모리 상한 옵션, `http`의 HTTPS를 `zig_tls` 사본으로 옮기기, `redis`의
    `rediss://`(다른 PC 담당), `toon` · `numeric` 쪽 디코드 옵션은 필요해지면. `sqlite` 쪽은 한 줄씩 읽는 커서,
    prepared statement 캐시, 사용자 함수, 백업 API, `sqlite3_interrupt`, 작업 스레드로 넘겨 fiber를 막지 않기,
    amalgamation을 산출물마다 컴파일하지 않게 정적 라이브러리 하나로 묶기(빌드 시간), 세 DB 모듈의 공통 트레이트.
  - tars-agent 프롬프트에 새 모듈(`postgres` · `mysql` · `sqlite` · `tls` · `pool`)과 디코드 옵션을 아직 옮기지 않았다.
    문법 변경은 없어 cyber.nvim에는 옮길 것이 없다.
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
- [x] numpy 같은 배열 모듈 `numeric`: 0.5.18로 나갔다(2026-12-30). 설계 · 결정 · 측정은
  `docs/specs/2026-12-29-nd-array-design.md`. `int` · `f32`의 `matmul`과 `sqrt` 등은 쓸 일이 생기면 연다.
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

바로 시작하려면: 등록부 `docs/study/10-findings-register.md`에서 위 "다음 할 일" 1 ~ 4의 후보 행을 읽고, 중요도와
고치기 난이도로 몇 건을 골라 사용자에게 순서를 보인 뒤 착수한다. N-186 ~ N-188은 끝났다. 다음 작은 후보는 N-304(조용한 오답) · N-305 · N-307이다. N-277(고르지 않은 가지의 정적 타입이 필요, 고른 가지로 막음을 넘기는 수정은 되돌림)과 N-279(N-278의 남은 형태)는 설계가 먼저다. N-281 · N-283은 리뷰까지 마쳤다. N-283의 남은 것(컴파일 시간 `!T` 감싸기, `??int` 리터럴, 컴파일 시간 `.?`)은 행 끝에 있다. 표시 장치를 넓히는 빌림 구멍(N-227, N-239, N-241, N-220)은 후속
구멍이 잘 나므로 사용자와 범위를 먼저 정한다. 새로 찾은 것을 등록할 때는 origin을 먼저 받는다. 네트워크 세션도 같은
등록부에 N-번호를 붙인다(2026-12-29에 N-263이 겹쳐 이쪽을 N-264로 바꿨다).

한 건의 흐름: 재현 → 원인(넓으면 Explore 서브에이전트) → 고침 → `src/test`에 시험(`behavior_test.zig`에 `run.case`
등록) → `task test` → Fable 리뷰(블로커는 고치고, 전부터 있던 것은 등록부에 새 N으로) → 등록부 행 · `unreleased.md` ·
결정 문서 → 커밋 → 사용자에게 보고. `task verify`는 몇 건을 묶어 한 번 돌린다.

시험 케이스의 기대값은 `cyber`의 stderr를 `--cytest: panic|error` 꼴로 옮겨 만든다. 전수 비교는
`git worktree add`로 기준 커밋을 따로 빌드하고 `xargs -P 6`으로 `cyber compile`을 돌린다. 구현마다 Fable 리뷰, 문서
반영, 커밋을 한다. Fable 리뷰는 `git archive <커밋>`으로 따로 빌드하게 해야 작업 트리의 수정과 섞이지 않는다.

- `core.cy` 줄이 밀리면 시험의 `core:N`을 `python3 src/tools/remap_core_lines.py`로 한 번 갱신한다. 두 번 돌리면 두 번
  밀린다.
- spawn을 쓰는 시험은 wasm에서 'unsupported'라서 `behavior_test.zig`의 스레드 묶음(`scope_spawn.cy` 근처)에 등록한다.
- `task verify`는 약 9분이다. 도는 동안 src를 고치지 않고, rc를 확인한 뒤에만 커밋한다.
- panic 시험의 기대값에 stdout이 섞이거나 'error: EvalError' 꼬리가 붙지 않게 한다. trace는 끝부분(ends-with)으로
  비교한다. `fn main()`이 있는 시험 파일에서 최상위 `main()`을 부르면 컴파일 오류다(자동 실행).
- Zig `Thread` 구조체에 필드를 더하면 ZThread 패딩 compileError가 난다. VM 쪽 상태는 큐나 상태 구조체에 둔다.
- `task verify`의 debug 단계에서 `modules/fiber_offload.cy`가 한 번 실패했다(`sleep 0.1` · `sleep 1`의 순서와 900 ms
  비교, 2026-12-29). 따로 5번 돌리면 통과했고 다시 돌린 verify도 통과했다. 부하에 따라 흔들리는 시험이다.
- 2026-12-29에 디스크가 가득 차 명령이 하나도 돌지 않았다. 세션 scratchpad에 비교용 `cyber` 바이너리 사본과 로그가
  18G 쌓였었다. 사본은 다 쓰면 지우고, 큰 작업 전에 `df -h`를 본다.

## 열린 구멍 · 작은 할 일

- 컴파일 시간(2027-01-02 재 봄, 사용자가 지금은 두기로 함): `table_convert` 시작이 3단계 끝보다 11.5% 느리다. 빌림 건전성
  수정을 따라 sema가 +5 ms. 싼 고침 둘(`prepareBranchTag`의 원문 훑기, `destructMayRunScript` 캐시, 합 약 2 ms)은
  `docs/specs/2026-12-25-perf-next-plan.md` 3단계 끝의 "재 본 것"에 있다. 빌림 작업 세션이 정리되면 한다.

- N-240 · N-241(2026-12-28, N-174 작업과 리뷰, 전부터 있음): `scope` 호출이 인자의 벡터 · 맵 안 리스트 원소를 빌려 주면
  표시하지 않는다(N-240). 결과를 바로 인자로 넘기거나(`h(1, t.fm())`) 전역 참조를 인자로 주면(`fstp(gp)`) 결과가 빌린
  원소를 표시하지 않는다(N-241). 재현은 `docs/study/repro/n240_*` · `n241_*`.
- N-239(2026-12-28, N-221 작업 중, 전부터 있음): 평범한 데이터 원소의 빌림(`t := &o.*[1][0]`, `[][]int`)은 바깥 버퍼만
  표시해서, 빌림을 거친 안쪽 slice 교체(`p.* = {}`)가 해제한 메모리를 읽는다. 재현은
  `docs/study/repro/n239_plain_elem_buffer_free.cy`.
- N-246 남은 것(성능): `HashMap.set`이 키를 값으로 넘겨 `Set.add`가 키를 세 번 복사한다. `Slice.@send`는 `@copy`만 있는
  원소를 바이트로 복사한다.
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
- 작은 것: `Slice == Span` 섞기 불가, 내려가는 범위의 `step_by`는 `for` 머리에서만 됨, `Duration.truncate` 없음,
  LSP에서 옵션 값의 `p.` 완성이 빈 목록(`.?`나 `?.`를 제안할 수 있다).
- 그 밖에: `deny_ffi`의 호스트 계약(`project_deny_ffi.md`), 키 단위 raw 입력(`project_std_stdin.md` 결정 11), wasm의
  `File.write`, `os.cmd`의 시험 `modules/os_cmd.cy`는 Windows에서 건너뛴다(`os_cmd_pipe.cy`는 돈다).
- 다시 걸리면 볼 마찰(결정 대기 아님): generator 안 `for` 너머 `yield`, generator를 slice로 모으기, slice `map`, 튜플
  분해, 두 분기가 이어지는 `!T` 처리(`project_result_if_unwrap.md`).

## 0.5.11 리뷰가 남긴 것 (다음 패치 후보)

- 한도 아래의 리터럴에서 원소마다 호출이 있으면 약 250개부터 'Too many local variables'다. 큰 리터럴은 2026-12-22에
  풀었다(N-127, `project_compiler_limits.md` 끝 절).
- N-126 `@send`가 만든 자원의 소유(`Trap`에 owner를 옮기는 `@send`. `File`은 끝)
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

## 시도했으나 실패한 / 피할 접근

- 분기 안의 빌림을 표시하는 것(N-226 리뷰): 표시는 문장 뒤에 경로를 다시 읽어서, 고르지 않은 분기의
  `m[key]`나 `xs[i]`까지 읽고 맞는 프로그램이 panic한다(N-220). `if (m.contains(key)) &m[key][0][0] else ...`가 깨져
  `str` 키는 분기에서 건너뛰게 했다(`sema_alias.lentKeyPath`). 보안 리뷰가 이를 fail-open이라 두 번 지적했으나 수정 전에도
  표시하지 않던 꼴이고, 컴파일 오류로 막으면 맞는 코드를 거부한다. 제대로는 N-220(분기 안에서 표시하거나 키가 없으면
  빈 범위)과 함께 고친다.
- N-238을 취소 정리에서 빼 둔 전역을 되돌려 고치는 것(2026-12-28): 리스트 · 맵 메서드 안에서 suspend할 수 있는 사용자
  코드는 원소의 `@deinit` · `@copy`뿐이고, 거기서 취소되면 원소가 반쯤 소멸한 채 남는다. 되돌리면 해제된 메모리를,
  파괴하면 이중 소멸을 만든다. 또 취소 정리 안에서는 숨은 지역 변수를 선언할 수 없다(`mir_lower`가 선언 순서를 요구).
- 제자리 연산의 키를 늘 숨은 지역 변수로 복사하는 것(N-236 리뷰): 평범한 키(`xs[ys[i]] += 1`)에도 사본이 생겼다. 키
  분석 중의 `@destruct` 호출 때문이었고, 비순수 호출만 세는 `ir.key_call_count`로 고쳤다.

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
