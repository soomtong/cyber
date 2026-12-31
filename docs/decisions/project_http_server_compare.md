# HTTP 서버 모듈 비교 (2026-12-09)

상태: 비교와 제안. 결정 전. `project_backend_server.md` 진행 순서 1단계(HTTP/1.1 서버 모듈)의 선행 문서다. 새 std 모듈은
다른 언어와 비교한 뒤 구현한다는 규칙(`CLAUDE.md`)과 `project_c10k_server_todo.md` 할 일 4번에 따른다.

## 범위

- 배치 전제는 nginx · Caddy 뒤의 API 백엔드다. TLS, 정적 파일, 느린 클라이언트 방어, 로드 밸런싱은 앞단이 맡는다.
- 그러므로 HTTP/1.1만 다룬다. nginx는 upstream으로 HTTP/1.1(또는 1.0)만 말한다. HTTP/2, TLS, WebSocket은 이 문서 밖이다.
- 비교 대상: Go `net/http`, Rust `hyper` · `axum`, Node.js `http`, Bun `Bun.serve`, Python `http.server` · `aiohttp`,
  Nim `asynchttpserver`, Zig `std.http.Server`.

## 확인한 정도

- Zig `std.http.Server`: 0.17.1 소스(`std/http/Server.zig`)를 읽었다.
- Cyber 쪽 제약: `src/std/net.cy` · `http.cy`와 `docs/docs.md`를 읽었다.
- 나머지 언어: 문서와 기억에 의존했다. 기본값 숫자에는 "확인 필요"를 붙였다. 구현에서 그 값을 쓰기 전에 각 공식 문서로
  다시 본다.
- 서버를 띄워 측정한 것은 없다.

## Cyber 쪽 제약

1. `net.Conn`은 `io.Reader`이고 `read(buf)`, `write(str | [&const]byte)`, `set_timeout(Duration)`, `close`, `@send`가
   있다. `Listener.accept()`는 `Conn`을 준다. 소켓은 모두 non-blocking이고 fiber 안의 대기는 그 fiber만
   멈춘다(`project_io_blocking_model.md` 규칙 3).
2. `http`의 클라이언트는 Zig 쪽(`_fetch`)이 요청 하나를 통째로 처리한다. 서버도 같은 방식으로 만들어 Zig가 연결을 쥐고
   I/O를 하면 Cyber fiber의 소켓 대기를 쓰지 못한다.
3. fiber가 panic하면 스레드가 panic하고 그 스레드의 fiber가 모두 끝난다(`docs.md` "Fiber panics"). spawn 스레드의
   panic은 `await`한 쪽으로 전해진다. 즉 한 스레드의 fiber 루프는 요청 단위 panic 격리를 줄 수 없고, 요청마다
   `spawn`하면 줄 수 있다. `project_backend_server.md`가 미확인으로 남긴 항목의 답이다.
4. `spawn`의 진입점은 이름 있는 함수나 캡처 없는 람다다. 클로저는 `Sendable`이 아니고 함수 포인터는 보낼 수 있다. (2026-12-31에 바뀜: 클로저를 인자로 보낼 수 있다, `project_closure_send.md`)
   `Conn`은 `@send`가 있어 `spawn serve(move conn, handler)`로 넘길 수 있다. 그래서 요청마다 `spawn`하는 모드에서는
   캡처하는 클로저를 핸들러로 쓸 수 없다. 공유 상태를 클로저로 쥐는 길이 막혀 있는 셈인데, 이는 배치 전제(상태는 Redis ·
   DB)와 맞는다.
5. 요청마다 스레드를 쓰면 워커마다 스택 16 MiB를 쓰고, 동시 처리는 CPU 수 + 최대 256이다(`project_c10k_server_todo.md`).
   프로세스당 동시 연결이 수십 개인 배치 전제에서는 문제가 되지 않는다.
6. (2026-12-29 정정) 연결마다 fiber를 띄울 수 있다. `scope` 블록의 fiber는 본문이 끝난 뒤에 돌지만, `^Scope.new()`를
   accept하는 fiber에 넘기면 도는 scope에 `s.start(f, {move conn})`로 더한다(`docs.md` "Sockets in a fiber"). 처음에는 못
   한다고 적었다.
7. 이름 규칙(`project_io_blocking_model.md` 규칙 5): 동기 꼴 함수는 하나만 두고, 기다리지 않는 것은 `try_`를 붙이며,
   시간 제한은 `Duration`으로 받는다.
8. wasm에는 소켓이 없다. 서버 모듈도 `error.Unsupported`다.

## Zig `std.http.Server`가 주는 것 (소스 확인)

- 연결 하나를 처음부터 끝까지 다룬다. `Server.init(in, out)`에 `Reader` · `Writer`를 주고, `receiveHead()`가 요청 머리를
  파싱한다. keep-alive 반복은 호출하는 쪽의 루프다.
- 머리 버퍼는 입력 `Reader`의 버퍼 크기다. 머리가 더 길면 `HttpHeadersOversize`다. 즉 머리 크기 한도는 버퍼 크기로
  정해진다.
- `Request.Head`: `method`, `target`, `version`, `expect`, `content_type`, `content_length`, `transfer_encoding`,
  `transfer_compression`, `keep_alive`. 헤더 이어쓰기(continuation)는 지원하지
  않는다(`HttpHeaderContinuationsUnsupported`). 전송 인코딩 일부도 오류다(`HttpTransferEncodingUnsupported`).
  `Connection` 헤더는 값이 `close`인지만 보고 `keep_alive`를 정한다. `HttpConnectionHeaderUnsupported`는 선언만 있고
  돌려주는 곳이 없다.
- 응답은 `respond(content, options)`(길이를 알 때)와 `respondStreaming`(Content-Length 또는 chunked)이다. HEAD는 본문을
  자동으로 뺀다. `respond`는 읽지 않은 요청 본문을 버리고 연결을 재사용할 수 있게 한다.
- `100-continue`와 WebSocket 업그레이드(`upgradeRequested`, `respondWebSocket`)를 다룬다.
- 없는 것: 라우팅, 본문 크기 한도, 시간 제한(`Io`와 소켓 쪽), 동시성, graceful shutdown. 모두 호출하는 쪽의 일이다.

판단: 통째로 감싸는 것은 맞지 않는다. 이 구현은 입출력이 Zig `Reader` · `Writer`라서 Cyber `net.Conn`(fiber 대기,
`set_timeout`, 스레드 정지 확인)과 맞물리지 않는다. 파서만 순수 함수로 빌리는 길이 남는다(아래 제안 B).

## 비교

### 층위와 구성

| | 서버와 라우터 | 라우팅 | 미들웨어 | 핸들러 |
| --- | --- | --- | --- | --- |
| Go | 둘 다 표준 라이브러리(`Server`, `ServeMux`) | 1.22부터 `GET /items/{id}` 패턴, `r.PathValue` | 함수 감싸기(`func(Handler) Handler`) | `Handler.ServeHTTP(w, r)`, `HandlerFunc`. 동기 꼴 |
| Rust | `hyper`는 서버만, `axum`이 라우터 | `Router::route`, extractor(`Path`, `Query`, `Json`, `State`) | `tower` 레이어(시간 제한, 본문 한도, 추적) | `async fn` |
| Node | 코어는 서버만, 라우터는 Express · Fastify | 코어에 없음 | 프레임워크 | `(req, res)` 콜백, 스트림 |
| Bun | `Bun.serve`에 `fetch`와 `routes` | `routes` 옵션 | 없음(함수 합성) | `fetch(req) -> Response`(웹 표준) |
| Python | `http.server`는 학습용, WSGI · ASGI로 서버와 앱을 분리 | 없음, 프레임워크 | WSGI · ASGI 미들웨어 | `BaseHTTPRequestHandler`, `aiohttp`는 `async def` |
| Nim | `asynchttpserver`는 서버만, 라우터는 jester · prologue | 없음 | 없음 | `proc(req) {.async.}` |
| Zig | 연결 하나의 머리 파싱과 응답 쓰기만 | 없음 | 없음 | 루프를 직접 쓴다 |

### 동시성과 응답 모양

| | 동시성 | 요청과 응답 | 본문 |
| --- | --- | --- | --- |
| Go | 연결마다 goroutine | `r *Request`, `w ResponseWriter`(쓰면 200이 암묵) | `r.Body` 스트림, `Flusher` |
| Rust | tokio 태스크 | `Request<Body>` → `Response<Body>` 값 | 스트림, 컬렉터 |
| Node | 한 스레드 이벤트 루프 | `req`, `res` 쓰기 객체 | 스트림 |
| Bun | 한 스레드 이벤트 루프 | `Request` → `Response` 값 | `req.json()`, `req.text()` 등 전체 읽기와 스트림 |
| Python | 스레드(`ThreadingHTTPServer`) 또는 asyncio | 핸들러 객체의 `wfile` 쓰기 / `aiohttp`는 `Response` 값 | `rfile` 스트림 / `await request.json()` |
| Nim | async 단일 스레드 | `req.respond(code, body, headers)` | `req.body`가 전체 문자열 |
| Zig | 호출하는 쪽 | `Request`와 `respond`/`respondStreaming` | `readerExpectContinue` 스트림 |

### 한도와 시간 제한의 기본값

기본값의 안전성이 언어마다 크게 다르다. "확인 필요"는 기억에 의존한 값이다.

| | 머리 크기 | 본문 크기 | 시간 제한 |
| --- | --- | --- | --- |
| Go | `MaxHeaderBytes` 1 MiB | 기본 무제한, `http.MaxBytesReader`로 직접 | 기본 모두 없음(0): `ReadHeaderTimeout`, `ReadTimeout`, `WriteTimeout`, `IdleTimeout`을 켜야 함 |
| Rust(axum) | hyper 설정 | `DefaultBodyLimit` 약 2 MB(확인 필요) | `tower` 레이어로 직접. hyper의 머리 읽기 시간 기본값은 확인 필요 |
| Node | `maxHeaderSize` 16 KiB(확인 필요) | 없음, 직접 센다 | `headersTimeout` · `requestTimeout` · `keepAliveTimeout`에 기본값이 있고 버전마다 달라졌다(확인 필요) |
| Bun | 확인 필요 | `maxRequestBodySize` 기본 128 MB(확인 필요) | `idleTimeout` 기본 10초(확인 필요) |
| Python `http.server` | 줄 64 KiB, 헤더 100개 | 직접 | 기본 없음, 학습용이라는 경고가 문서에 있다 |
| aiohttp | 확인 필요 | `client_max_size` 1 MiB(확인 필요) | 종료 대기 `shutdown_timeout` 등 |
| Nim | 확인 필요 | `maxBody` 기본 8 MiB(확인 필요) | 없음 |
| Zig | 입력 버퍼 크기 | 직접 | 직접 |

### 운영 기능

| | graceful shutdown | 핸들러 panic · 예외 | 스트리밍 응답 |
| --- | --- | --- | --- |
| Go | `Server.Shutdown(ctx)` | 서버가 연결 단위로 recover하고 로그, 연결을 닫는다 | `Flusher` |
| Rust | `with_graceful_shutdown(신호)`(axum) | tokio 태스크에서 격리돼 그 연결만 끊긴다. `CatchPanic` 레이어로 500 | 본문 스트림 |
| Node | `server.close()` + `closeIdleConnections` | 핸들러의 동기 throw는 잡히지 않아 프로세스가 죽는다(프레임워크가 감쌈) | `res.write` |
| Bun | `server.stop()` | `error(err)` 핸들러로 500 | `ReadableStream` |
| Python | `shutdown()`을 다른 스레드에서 / aiohttp는 `run_app`이 신호를 처리 | 요청 스레드에서 예외를 로그하고 연결을 닫는다 / aiohttp는 500 | `wfile` / `StreamResponse` |
| Nim | `close()` | 확인 필요 | `respond` 여러 번 |
| Zig | 없음 | 오류 값. panic은 프로세스 | `respondStreaming` |

## 읽어낸 교훈

1. 기본값이 위험한 쪽이 사고를 낸다. Go는 시간 제한이 모두 꺼진 채 시작하는 것이 잘 알려진 함정이고, Node는 나중에 기본
   시간 제한을 넣었다. aiohttp · Bun · Nim은 본문 한도가 기본으로 있다. Cyber는 헤더 크기, 본문 크기, 머리 읽기 시간,
   유휴 시간의 한도를 기본으로 켜고, 옵션은 끄는 쪽에 둔다.
2. 서버와 프레임워크를 나누는 언어가 많다(Rust `hyper`/`axum`, Node 코어/Express, Python WSGI). Go는 표준 라이브러리에
   작은 라우터까지 넣어 얻은 이익이 크다. Cyber가 라우터를 std에 둘지는 정해야 한다(제안 E).
3. 핸들러가 값을 돌려주는 꼴(Bun, Rust, aiohttp)과 쓰기 객체를 받는 꼴(Go, Node)이 있다. 값 꼴은 테스트와 미들웨어가
   쉽고 Cyber의 ownership과도 맞는다. 쓰기 객체 꼴은 스트리밍이 자연스럽다. 값 꼴로 시작하고 스트리밍은 따로 더하는 길이
   있다.
4. 요청 단위 panic 격리는 Go · tokio · aiohttp가 서버 쪽에서 해 준다. Cyber에서는 fiber가 이것을 주지 못한다(제약 3).
   격리가 필요하면 요청마다 `spawn`이 유일한 길이고, 필요 없으면 한 스레드 fiber가 더 싸다. 서버 모듈이 둘 다 지원하되
   핸들러 시그니처는 같아야 한다. 그래야 모드를 바꿔도 사용자 코드가 그대로다.
5. graceful shutdown은 서버 API에 처음부터 들어 있어야 한다(Go `Shutdown`, axum `with_graceful_shutdown`). 뒤에 붙이면
   연결 추적을 다시 짜야 한다. Cyber에는 `os.trap`과 `wait(timeout)`이 이미 있다.
6. Zig처럼 연결 하나만 다루는 낮은 층은 재사용하기 좋지만, 루프, 한도, 종료를 모두 사용자가 짜게 된다. 스크립트 언어의
   std에는 `serve` 한 번으로 돌아가는 층이 있어야 한다.
7. nginx 뒤에서는 요청 본문이 보통 버퍼링되어 `Content-Length`로 온다(기본 `proxy_request_buffering on`). 그래서 chunked
   요청 본문 지원은 1단계에서 미룰 수 있다. 반대로 keep-alive는 필요하다. nginx가 upstream 연결을 재사용하려면 서버가
   `Connection: keep-alive`를 받아 주어야 한다(`proxy_http_version 1.1`, `keepalive`).

## 제안 (미결정)

### A. 위치

별도 모듈로 둔다(이름 후보: `http_server`, `httpd`). `http`는 Zig 클라이언트 바인딩이고 서버는 `net` 위 Cyber 코드라
구성이 다르다. 클라이언트만 쓰는 스크립트가 서버 코드를 싣지 않게 하는 쪽이 낫다. `os`를 `time`과 합치면 시작이 1.6 ms
늘었던 사례(`project_io_blocking_model.md`)가 있기 때문이다. 서버 코드를 `http`에 넣은 시작 비용은 재 보지 않았다.

### B. 파싱 위치

| 후보 | 장점 | 단점 |
| --- | --- | --- |
| 1. Cyber로 최소 파서(요청 줄, 헤더, `Content-Length`) | 의존이 없고 fiber 대기와 한도 검사를 직접 쥔다 | 바이트코드 VM이라 헤더 파싱이 느릴 수 있다(미측정) |
| 2. Zig `Request.Head.parse`를 순수 함수로 `#[bind]` | 검증된 파서, 빠름 | 일부 헤더를 오류로 거절하는 정책을 받아들여야 한다. 문자열을 Cyber `str`로 복사하는 비용 |
| 3. `std.http.Server` 통째로 감싸기 | 코드가 가장 적다 | 제약 2와 충돌. fiber 대기와 정지 확인이 안 된다 |

권장은 1로 시작해서 API를 굳히고, 측정에서 파싱이 병목이면 2로 내리는 것이다(원칙 4). 3은 택하지 않는다.

### C. API 스케치 (이름과 모양은 예시)

```cy
use net
use http_server

fn handle(req &http_server.Request) -> !http_server.Response:
    if req.method == 'GET' and req.path == '/health':
        return http_server.text('ok')
    return http_server.json({ok: true})

l := net.listen('127.0.0.1', 8080)!
http_server.serve(l, handle, {})!
```

- `Request`: `method`, `path`, `query`(`url.Query`), `headers`(소문자 이름), `body`(`[]byte`, 한도 안), `header(name)`.
- `Response`: `status`, `headers`, `body`. 헬퍼는 `text`, `json`, `redirect`다. 클라이언트의 `http.Response`와 이름이
  겹치지 않게 모듈 안에 둔다.
- 핸들러가 `!Response`를 돌려주면, 그 오류는 500으로 만들고 로그한다. 오류 응답을 쓰는 것은 핸들러의 몫이다.
- 한도 옵션(모두 `Duration` 또는 바이트, 기본값은 켜 둔다): `max_header_bytes`, `max_body_bytes`, `header_timeout`,
  `idle_timeout`, `write_timeout`. 기본값 숫자는 구현할 때 측정과 위 표로 정한다.
- 종료: `serve`가 `Server` 핸들을 돌려주거나 `Server.shutdown(timeout)`을 받아, `os.trap`과 함께 진행 중인 요청을 끝내고
  닫는다.

### D. 동시성 모드

같은 핸들러 시그니처로 모드를 옵션 하나로 고른다.

| 모드 | 동작 | 장점 | 단점 |
| --- | --- | --- | --- |
| fiber | 한 스레드에서 `accept`하는 fiber N개 | 힙 공유 가능, 가볍다 | 핸들러 panic이 스레드(서버 전체)를 끝낸다. 순환 누수가 프로세스가 끝날 때까지 쌓인다 |
| thread | 연결마다 `spawn serve(move conn, handler)` | panic이 `await`로 격리, 스레드 끝에서 힙 회수와 순환 검사 | 핸들러는 함수 포인터(캡처 없음), 힙 공유 불가, 동시 CPU + 256 |

keep-alive 연결이 오래 살면 thread 모드의 "요청 단위"는 사실 "연결 단위"다. 연결 안에서 요청마다 격리하려면 요청 하나를
`spawn`으로 처리하는 변형이 필요하다. 그 비용(요청마다 스레드 전달과 복사)은 재 봐야 한다.

배치 전제(상태는 Redis · DB)에서는 thread 모드가 장기 실행에 더 안전하다. 처음 프로토타입은 두 모드의 비용을 같은
부하에서 비교한다.

### E. 라우터

첫 단계에서는 서버 모듈에 `Router`를 넣지 않고 핸들러 하나만 받는다. 라우터는 같은 모듈 안의 별도 타입으로 두는 후보가
있다. Go 1.22식 패턴(`GET /users/{id}`)을 Cyber `switch`와 `str` 일치로 구현하고, 핸들러 테이블은 함수 포인터 목록으로
둔다. thread 모드에서 보낼 수 있으려면 라우터 데이터도 `Sendable`이어야 한다(함수 포인터는 가능, 클로저는 불가).

## 정할 것

- [ ] 모듈 위치와 이름(A).
- [ ] 파싱 위치(B): 1로 시작하는 것에 동의하는지.
- [ ] 핸들러 시그니처: `fn(&Request) -> !Response` 값 꼴로 시작할지, 스트리밍 응답을 처음부터 넣을지.
- [ ] 첫 프로토타입의 동시성 모드: fiber만 먼저인지, 두 모드를 함께인지(D).
- [ ] 라우터를 std에 둘지(E).
- [ ] 기본 한도 숫자(머리 크기, 본문 크기, 시간 제한)와 네 가지 옵션 이름.
- [ ] 연결 안에서 요청 단위로 격리할지, 연결 단위로 둘지.

## 다음 단계

최소 프로토타입(요청 줄과 헤더 파싱, 고정 응답, keep-alive)을 만들어 다음을 잰다. 결정은 그 결과로 한다.

1. 한 프로세스의 요청 처리량과 지연(`wrk` 또는 `oha`), fiber 모드와 thread 모드 비교.
2. Cyber 파서의 요청당 비용과, 병목이면 Zig 파서로 내렸을 때의 차이.
3. 핸들러 panic이 두 모드에서 어떻게 번지는지(실측).
4. 서버 모듈을 싣는 시작 비용(`use http_server`와 `use http`의 차이).
5. nginx 뒤에서 keep-alive 재사용 확인.
