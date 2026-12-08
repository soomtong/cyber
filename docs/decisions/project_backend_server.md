# 세 번째 용도: Node.js · Bun 대신 쓰는 백엔드 서버

2026-12-08, 사용자 결정. 사용자의 개인 목표다. TS/JS 기반 Node.js · Bun 경력이 길고, 그 스택 대신 쓸 백엔드 서버를
Cyber로 만들려 한다. `project_direction.md` "용도"의 세 번째 항목이다.

## 위치

- 앞의 두 용도(스크립트 CLI, tars-agent 임베딩)와 부딪히면 앞의 둘이 먼저다. 서버 기능은 `std` 모듈(`http` 서버 쪽 등)로
  넣고 core · VM에 서버 전용 비용을 얹지 않는다. 임베딩의 작은 구성(`-Dffi=false`)과 시작 시간은 그대로 기준이다.
- 바이트코드 VM 하나로 한다. 네이티브 백엔드가 서버 성능 때문에 필요해 보이면 그때 따로 결정한다(`project_direction.md` "백엔드").
- 비교 대상은 Node.js · Bun이 주고, 동시성 모델은 Go(`net/http`)를 함께 본다. 핸들러를 동기 코드처럼 쓰는 Go 꼴이
  `async`/`await` 색칠이 없는 Cyber의 `spawn` · fiber와 맞는다.

## 지금 있는 것 (2026-12-08 확인)

- TCP: `net.listen` · `Listener.accept` · `Conn`(`io.Reader`, `set_timeout`, `@send`로 다른 스레드에 넘김).
- 동시성: `spawn f(args)`(작업자 스레드, Future), fiber와 `scope` 구조적 동시성. 기다리는 C 호출은
  `c.blocking_begin()` · `c.blocking_end()`로 CPU 몫에서 빠지고, 작업자는 CPU 수보다 최대 256개까지 더 뜬다(`project_net.md`).
- `http` 클라이언트(Zig `std.http.Client`, HTTPS · 리다이렉트 · gzip/zstd), `json`, `regex`, `time`, `os.get_env`, `io.Scanner`, `test`.

## 빈 곳

Node · Bun에서 당연한 것 가운데 없는 것. 위에서부터 서버 하나를 띄우는 데 필요한 순서다.

1. HTTP 서버: 요청 파싱 · 응답 쓰기 · keep-alive · chunked · 본문 크기 제한 · 시간 제한. Zig std에 `std.http.Server`
   (HTTP/1.1)가 있어 `http.zig`의 클라이언트처럼 감쌀 수 있다. 라우팅 · 미들웨어는 그 위의 Cyber 코드.
2. URL · 질의 문자열 · 폼 파싱, 퍼센트 인코딩, 쿠키, MIME 표.
3. 동시성 모델. 지금 가능한 것은 연결마다 `spawn`하는 스레드 모델이다(동시 연결 수가 작업자 상한에 묶인다).
   Node · Bun · Go처럼 연결을 수천 개 붙들려면 이벤트 루프(kqueue · epoll · IOCP)가 fiber를 깨우는 netpoller가 필요하고,
   `project_net.md`가 "fiber와 소켓 연동"으로 미뤄 둔 일이다.
4. 암호: SHA-256 · HMAC(세션 · JWT 서명), 안전한 난수 토큰, base64 · hex, UUID. Zig `std.crypto`에 있다.
5. TLS 서버: Zig std에는 TLS 클라이언트(`std.crypto.tls.Client`)뿐이다. 처음에는 앞에 리버스 프록시(Caddy · nginx)를 둔다.
6. 데이터베이스: SQLite(FFI 또는 내장), PostgreSQL wire 프로토콜(`net` 위 Cyber 코드로 가능).
7. WebSocket, 정적 파일 서빙, 구조적 로그, 시그널을 받은 graceful shutdown.
8. 패키지 · 의존성 관리. npm 생태계를 대신할 길이 없다. 지금은 `use 'path.cy'`와 std가 전부다.

## 진행 방식

- 원칙 4(작게 시작하고 마찰을 잰 뒤 넓힌다)를 따른다. 먼저 스레드 모델로 `http` 서버 API를 만들고, 그 API가 나중에
  netpoller로 바뀌어도 사용자 코드가 그대로이도록 핸들러를 동기 함수로 둔다(Go와 같다).
- 예제 하나로 마찰을 드러낸다: JSON API 서버(라우팅, 질의 파싱, 오류 응답, SQLite 또는 메모리 저장소). 다른 예제와 같은
  규칙(`docs/dev-notes.md` "예제 작업 규칙")으로 마찰은 언어 · std에서 고친다.
- 새 std 모듈은 Rust · Zig · Nim · Python과 함께 Node · Bun · Go의 API를 비교한 뒤 정한다.

## 정할 것

- [ ] 시작 시점: 지금의 karan Networking 예제(site checker · IP 조회) 뒤인지, 그 자리에 넣을지.
- [ ] `http` 모듈에 서버를 더할지, `http.server` 같은 따로 된 모듈로 둘지.
- [ ] netpoller(빈 곳 3)를 언제 할지. 동시 연결 수 목표가 정해지면 판단한다.
- [ ] DB는 SQLite부터인지 PostgreSQL부터인지.
