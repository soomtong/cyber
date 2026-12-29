# 연결 1만 개를 받는 웹 서버 (할 일)

상태: 미착수. 2026-12-08에 사용자가 "Cyber lang 으로 nodejs 10K 지원하는 단순 웹 서버 구현도 가능한가?"라고 물었고, 답을
듣고 "지금은 아닙니다. 할일 목록 문서만 써두고 추후 목표를 다시 검토하겠습니다."라고 했다. 시작 전에 목표(동시 연결 수,
처리량, 단일 · 다중 스레드)를 사용자와 다시 정한다.

## 2026-12-07 현재

- 동시성은 `spawn`(스레드)만 소켓을 기다릴 수 있다. 워커 풀은 CPU 수 - 1에, 소켓에서 기다리는 워커를 최대 256개 더
  띄운다(`src/worker.zig`의 `MaxBlockedWorkers`). 워커 스택은 16 MiB다. 동시에 처리하는 연결은 약 CPU + 256개이고,
  나머지는 큐에서 기다린다.
- fiber는 512 B 스택에서 자라 싸다. 그러나 fiber 안의 `net` 대기가 스레드 전체를 막았다(`project_io_blocking_model.md`
  규칙 3). 규칙 3은 2026-12-08에 진행 중이다.
- `http`는 클라이언트뿐이다. 서버 모듈이 없다.

## 할 일

1. 규칙 3: fiber 안 `net` 대기를 스레드의 poller(kqueue · epoll · WSAPoll)에 맡긴다. 길목은 `net.cy`의 `wait_until`이다.
   (2026-12-08 됨, `project_io_blocking_model.md` "규칙 3 구현")
2. 규칙 4: fiber 안의 막히는 호출(DNS, `http`, `os.cmd`)을 워커 풀로 넘긴다. (2026-12-08 됨, 파일은 넘기지 않음)
3. 시험: TCP 에코 서버를 fiber로 만들고(`scope` + 연결마다 `s.start`) 동시 연결 1만 개를 받는다. 메모리(연결당 바이트)와
   지연을 잰다.
   - poller가 fd 1만 개에서 버티는지 본다(macOS `ulimit -n`). kqueue나 epoll이면 문제없고 `poll` 배열이면 O(n)이다.
     2026-12-08의 규칙 3은 대기마다 `poll` 배열을 새로 만든다(O(n)). 한 스레드 fiber 에코 100개는 170 ms다.
   - `listen` backlog가 128이라, 한꺼번에 붙으면 129번째부터 macOS가 연결을 끊는다(`ConnectionReset`). Go는
     `somaxconn`을 읽는다. 서버라면 backlog를 키우고 accept를 따로 도는 fiber로 둔다.
4. HTTP 서버 모듈: Go `net/http`, Rust `hyper` · `axum`, Python `http.server` · `aiohttp`, Zig `std.http.Server`, Nim
   `asynchttpserver`를 비교한 결정 문서를 먼저 쓴다. 다룰 것은 요청 줄 · 헤더 · 본문(`Content-Length`, chunked),
   keep-alive, 응답 쓰기, 크기 한도, 느린 클라이언트 시간 제한이다.
5. 여러 코어: 스레드마다 루프를 하나씩 둔다(`SO_REUSEPORT` 또는 accept 하나에서 나눠 주기). `spawn`으로 넘기는 `Conn`은
   `@send`가 있다.
6. 예제 `examples/http_server.cy`를 만들고 부하를 잰다(`wrk` 또는 `oha`, 동시 1만). Node와 같은 기계에서 비교한다.

## 정할 것

- (2026-12-29 풀림: `s := ^Scope.new()`를 accept하는 fiber에 넘기고 `s.start(f, {move conn})`로 더한다. 서버 API는
  `docs/specs/2026-12-28-networking-plan.md` 3절) 연결마다 fiber 하나를 두는 길. `scope` 블록의 fiber는 본문이 끝난 뒤 돌고, 도는 scope를 fiber에 `&&s`로 넘기면 borrow
  오류다('This needs exclusive access to `s`, but another borrow of it is alive.'). 지금 되는 꼴은 같은 listener에서
  `accept`하는 fiber N개(동시 N 연결)다(docs.md "Sockets in a fiber"). 도는 scope에 fiber를 더하는 길(`Scope`의 핸들,
  nursery를 fiber에 넘기는 Trio 꼴)을 서버 API와 함께 정한다.

- 서버 API의 모양: 핸들러 함수(`fn(req) -> Response`) 하나인지, 라우터를 둘지.
- 한 스레드 루프로 할지, 처음부터 스레드마다 루프를 둘지.
- TLS는 미룬다(클라이언트도 std TLS를 쓴다).
