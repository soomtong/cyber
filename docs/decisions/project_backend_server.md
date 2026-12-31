# 세 번째 용도: Node.js · Bun 대신 쓰는 백엔드 서버

2026-12-08, 사용자 결정. 사용자의 개인 목표다. 사용자는 TS/JS 기반 Node.js · Bun 경력이 길고, 그 스택 대신 쓸 백엔드
서버를 Cyber로 만들려 한다. `project_direction.md` "용도"의 세 번째 항목이다.

## 위치

- 앞의 두 용도(스크립트 CLI, tars-agent 임베딩)와 부딪히면 앞의 둘이 먼저다. 서버 기능은 `std` 모듈(`http` 서버 쪽 등)로
  넣고, core와 VM에 서버 전용 비용을 얹지 않는다. 임베딩의 작은 구성(`-Dffi=false`)과 시작 시간은 그대로 기준이다.
- 바이트코드 VM 하나로 한다. 네이티브 백엔드가 서버 성능 때문에 필요해 보이면 그때 따로 결정한다(`project_direction.md`
  "백엔드").
- 비교의 주된 대상은 Node.js와 Bun이고, 동시성 모델은 Go(`net/http`)를 함께 본다. Go는 핸들러를 동기 코드처럼 쓴다. 이
  꼴이 `async`/`await` 색칠이 없는 Cyber의 `spawn` · fiber와 맞는다.

## 배치 전제: 리버스 프록시 뒤의 API 백엔드 (2026-12-09, 사용자 결정)

Cyber는 "단순한 API 백엔드"만 맡는다. 나머지는 검증된 외부 구성 요소에 맡긴다. Node.js 초창기에 pm2로 대형 서비스를
받치던 구성과 같다.

| 계층 | 맡을 것 |
| --- | --- |
| nginx · Caddy | TLS, 로드 밸런싱, 정적 파일, 압축, 요청 크기 · 느린 클라이언트 제한, 레이트 리밋, 헬스체크 |
| Redis | 세션, 캐시, 분산 락, 레이트 리밋 카운터, 큐(스레드 사이 공유 메모리를 대신함) |
| PostgreSQL 등 | 영속 데이터 |
| systemd · Docker 등 | 프로세스 N개 기동, 재시작, 롤링 배포(pm2 역할) |
| Cyber | 라우팅, 검증, 비즈니스 로직, DB · Redis 호출, JSON 응답 |

이 전제가 약점을 푸는 방식:

- Cyber에는 스레드 사이 공유 메모리가 없다(`docs.md` Concurrency: 공유 메모리 · 채널은 계획 없음). 프로세스를
  stateless로 두고 상태는 Redis · DB에 둔다.
- `^T` 순환 검사는 프로그램이나 spawn 스레드가 끝날 때 한 번만 돈다. 그래서 한 스레드로 오래 도는 fiber 서버에서는
  누수가 종료 때까지 쌓인다. 안전망으로 프로세스 롤링 재시작이나 메모리 상한 재시작(systemd `MemoryMax`, pm2의
  `max_memory_restart`와 같은 역할)을 쓴다. 순환은 개발 중에 잡는다. 핸들러를 부른 뒤 프로그램을 끝내는 테스트를 CI에서
  돌리면 종료 검사가 순환을 찾는다.
- 프로세스 하나가 받는 연결이 수십 개 수준이라 netpoller(O(n) `poll`)와 `listen` backlog 128 문제는 급하지 않다.
- 프로세스 하나는 한 스레드의 fiber 루프로 단순하게 두고, 코어는 프로세스 수로 쓴다.

이 전제에서는 TLS 서버(빈 곳 5), 정적 파일 서빙(7), netpoller(3), 스레드 간 공유 상태가 필수가 아니다. WebSocket과 SSE는
nginx를 통과시킬 수는 있지만 백엔드의 긴 연결 처리가 따로 필요하므로 첫 단계의 범위 밖이다.

주의점(구현 때 확인):

- 핸들러 panic이 프로세스 전체를 죽이는지 확인하지 않았다. 서버 모듈에서 요청 단위로 격리할 수 있는지 가장 먼저
  시험한다. spawn 스레드의 panic은 `await`한 쪽으로 전해진다.
- 프로세스 안 캐시는 프로세스끼리 어긋난다. 짧은 TTL로 두거나 쓰지 않고, 일관성이 필요하면 Redis를 쓴다.
- Redis · DB 연결은 프로세스당 풀로 재사용한다. 풀이 `^T` 순환을 만들지 않게 인덱스로 설계한다.
- 무중단 배포: SIGTERM(`os.trap`)을 받으면 listener를 닫고 진행 중인 요청을 끝낸 뒤 종료한다. 기다리는 시간의 상한은
  `wait(timeout)`으로 둔다.
- 프로세스 N개의 메모리 기준선은 재지 않았다. VM과 모듈을 싣는 데 프로세스마다 약 2 MB 이상이
  든다(`project_memory_limit.md`).

## 지금 있는 것 (2026-12-08 확인)

- TCP: `net.listen` · `Listener.accept` · `Conn`. `Conn`은 `io.Reader`이고 `set_timeout`이 있으며, `@send`로 다른
  스레드에 넘길 수 있다.
- 동시성: `spawn f(args)`(작업자 스레드, Future), fiber와 `scope` 구조적 동시성. 기다리는 C 호출은 `c.blocking_begin()`
  · `c.blocking_end()`로 CPU 몫에서 빠지고, 작업자는 CPU 수보다 최대 256개까지 더 뜬다(`project_net.md`).
- `http` 클라이언트(Zig `std.http.Client`, HTTPS · 리다이렉트 · gzip/zstd), `json`, `regex`, `time`, `os.get_env`,
  `io.Scanner`, `test`.

## 빈 곳

Node · Bun에서는 당연하지만 Cyber에는 없는 것이다. 위에서부터 서버 하나를 띄우는 데 필요한 순서다.

1. HTTP 서버: 요청 파싱, 응답 쓰기, keep-alive, chunked, 본문 크기 제한, 시간 제한. Zig std에
   `std.http.Server`(HTTP/1.1)가 있어 `http.zig`의 클라이언트처럼 감쌀 수 있다. 라우팅과 미들웨어는 그 위의 Cyber 코드로
   둔다.
2. URL · 질의 문자열 · 폼 파싱, 퍼센트 인코딩, 쿠키, MIME 표.
3. 동시성 모델. 지금 가능한 것은 연결마다 `spawn`하는 스레드 모델이고, 동시 연결 수가 작업자 상한에 묶인다. Node · Bun ·
   Go처럼 연결을 수천 개 붙들려면 이벤트 루프(kqueue · epoll · IOCP)가 fiber를 깨우는 netpoller가 필요하다.
   `project_net.md`가 "fiber와 소켓 연동"으로 미뤄 둔 일이다.
4. 암호: SHA-256 · HMAC(세션 · JWT 서명), 안전한 난수 토큰, base64 · hex, UUID. Zig `std.crypto`에 있다.
5. TLS 서버: Zig std에는 TLS 클라이언트(`std.crypto.tls.Client`)뿐이다. 처음에는 앞에 리버스 프록시(Caddy · nginx)를
   둔다.
6. 데이터베이스: SQLite(FFI 또는 내장), PostgreSQL wire 프로토콜(`net` 위 Cyber 코드로 가능). 2027-01-01 기준 셋 다 있다: `postgres` · `mysql`(wire), `sqlite`(amalgamation 내장, `project_sqlite.md`).
7. WebSocket, 정적 파일 서빙, 구조적 로그, 시그널을 받은 graceful shutdown.
8. 패키지 · 의존성 관리. npm 생태계를 대신할 길이 없다. 지금은 `use 'path.cy'`와 std가 전부다.

## 진행 순서 (배치 전제 기준, 2026-12-09)

0. 서버가 아닌 것부터: CLI, 배치, 크론, 사내 도구를 옮겨 언어 마찰을 싸게 겪는다. `http` 클라이언트, `json`, `os.trap`,
   `retry`로 할 수 있다.
1. HTTP/1.1 서버 모듈: 요청 파싱, 응답, keep-alive, 본문 크기 제한, 시간 제한, 요청 단위 panic 격리, graceful shutdown.
   핸들러는 동기 함수다. 상태 없는 작은 서비스(웹훅 수신기, 내부 API) 하나를 nginx 뒤에 둔다.
2. 저장소: Redis 클라이언트(RESP, `net` 위 Cyber 코드: GET · SET · EXPIRE · INCR · 파이프라인부터)와 DB 하나. Redis 쪽은 `redis` 모듈로 끝났다(2026-12-31, 연결 풀 · 자동 재연결 포함). 프로세스를
   여러 개 띄우므로 PostgreSQL이 맞고, SQLite는 한 프로세스에서 쓰기를 직렬화해야 한다.
3. 운영성: 헬스체크, 구조적 로그, 메모리 상한 재시작, 쿠키 · multipart 파서(없음), 순환 검사 CI 테스트.
4. 규모: 프로세스 한 개의 처리량과 지연을 `wrk` · `oha`로 재고 프로세스 수를 늘려 본다. netpoller와 C10K는 이 측정에서
   한계가 보일 때 한다(`project_c10k_server_todo.md`).

예제로 JSON API 서버와 nginx · systemd(또는 Docker Compose) 구성을 함께 문서화한다. 첫 예제는 `examples/api_cache.cy`(느린 JSON API 앞의
Redis 캐시 · 클라이언트별 레이트 리밋, 2026-12-31)이고, nginx `upstream`과 포트마다 프로세스를 띄우는 systemd 템플릿은
매뉴얼 "HTTP server" 절에 있다. 예제에서 드러난 마찰로 `net.Conn.peer()`와 `http_server.Request.remote`(클라이언트 주소),
`redis`의 `set(key, bytes, opts)`를 더했다.
두 번째 예제는 `examples/tasks_api.cy`(PostgreSQL 위의 JSON API, 2026-12-31, SQL 클라이언트 계획 6단계)다. 드러난 마찰:
`Conn`을 빌린 함수가 `error.Server`로 끝나면 그 `Conn`은 이미 돌아가 SQLSTATE를 읽을 수 없었다. 그래서 `postgres` ·
`mysql`의 풀이 돌아오는 `Conn`의 마지막 문장 오류를 `pool.last_error()`에 남긴다(오류가 값을 싣지 못하는 언어라 Go
`*pgconn.PgError` · Rust `sqlx::Error::Database` 대신 이 길). Fable 리뷰로 `get`이 빌려줄 때 지우게 했다(남은 옛 오류를
다른 요청이 읽던 것). `pg.pool`이 첫 연결에서 실패하면 까닭을 잃던 것도 `pool(cfg, opts, &&why)`로 고쳤다. 예제는 SQLSTATE
22 · 23을 400으로, 그 밖을 503으로 답하고 로그에 비밀번호를 쓰지 않는다. `json.decode`가 `str` 필드에 숫자를 글로 받던 것(`{"title": 5}`가
`"5"`, 큰 ID를 위한 결정)은 기본을 두고 `json.DecodeOptions{strict, ignore_unknown}`을 더해 풀었다(`project_std_json_toon.md`). Debug 빌드는 이 예제를 컴파일하는 데 28초 걸린다(ReleaseSafe 0.4초, `api_cache.cy`도 24초): 원래 있던 Debug 속도다.

## 진행 방식

- 원칙 4(작게 시작하고 마찰을 잰 뒤 넓힌다)를 따른다. 먼저 스레드 모델로 `http` 서버 API를 만든다. 핸들러는 Go처럼 동기
  함수로 둔다. 그래야 나중에 netpoller로 바뀌어도 사용자 코드가 그대로다.
- 예제 하나로 마찰을 드러낸다: JSON API 서버(라우팅, 질의 파싱, 오류 응답, SQLite 또는 메모리 저장소). 다른 예제와 같은
  규칙(`docs/dev-notes.md` "예제 작업 규칙")에 따라 마찰은 언어와 std에서 고친다.
- 새 std 모듈은 Rust · Zig · Nim · Python과 함께 Node · Bun · Go의 API를 비교한 뒤 정한다.

## 정할 것

- [ ] 시작 시점: 지금의 karan Networking 예제(site checker · IP 조회) 뒤인지, 그 자리에 넣을지.
- [ ] `http` 모듈에 서버를 더할지, `http.server` 같은 따로 된 모듈로 둘지.
- [ ] netpoller(빈 곳 3)를 언제 할지. 배치 전제로 우선순위가 내려갔고, 프로세스 한 개의 측정에서 한계가 보이면 판단한다.
- [ ] DB는 SQLite부터인지 PostgreSQL부터인지. 프로세스를 여러 개 띄우는 전제로는 PostgreSQL 쪽이다(잠정).
- [ ] 첫 이전 대상 서비스(상태 유무, 외부 의존, 예상 동시 접속).
- [ ] 프로세스 모델: 한 스레드 fiber 루프에 프로세스 여러 개(공유 상태 가능)인지, 요청마다 `spawn`(요청 격리, 스레드 끝
  순환 검사와 힙 회수)인지. 공유 캐시가 필요 없으면 후자가 장기 실행에 더 안전하다.
- [x] Redis 클라이언트를 std 모듈로 둘지(`redis`), 예제 코드로 시작할지: std 모듈 `redis`로 구현했다(2026-12-31, RESP3 기본 · RESP2로 내려감, `project_redis.md`). 연결 풀과 자동 재연결도 넣었다(같은 날).
