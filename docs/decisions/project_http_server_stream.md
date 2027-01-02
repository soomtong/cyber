# `http_server` 스트리밍 응답 · SSE · WebSocket 업그레이드 (2027-01-01)

`http_server`는 `Response.body` 하나를 `Content-Length`로 쓰고 keep-alive 루프로 돌아갔다. 연결을 붙들고 조금씩 쓰는
응답(SSE, 긴 출력)과 101 뒤에 연결을 넘기는 업그레이드(WebSocket)가 없었다(`project_backend_server.md` 주의점 7).
세 가지를 한 토대로 더한다: 응답 머리를 쓴 뒤 그 연결의 fiber에서 사용자 함수를 부른다.

## 비교

| | 스트리밍 | SSE | 업그레이드 |
| --- | --- | --- | --- |
| Go `net/http` | `w.Write` + `Flusher.Flush`, 길이 없으면 chunked | 직접 쓴다 | `Hijacker.Hijack()` → `net.Conn` + `bufio` |
| Node `http` | `res.write` 여러 번, chunked | 직접 쓴다 | `server.on('upgrade', (req, socket, head))` |
| Bun `Bun.serve` | `ReadableStream` 본문 | 직접 쓴다 | `server.upgrade(req)` + `websocket` 핸들러 묶음 |
| Python Starlette | `StreamingResponse(iter)` | `sse-starlette` 패키지 | `WebSocket` 라우트 |
| Rust axum | `Body::from_stream` | `Sse<Stream<Event>>` + `KeepAlive` | `WebSocketUpgrade::on_upgrade(fn(WebSocket))` |
| Zig `std.http.Server` | `respondStreaming` + `flush` | 없음 | `upgradeRequested` · `respondWebSocket` |

## 정한 것

1. 응답을 돌려주는 모양은 그대로 두고 `Response.stream ?Func[fn(&&Stream) -> !void]`를 더한다(axum `Body::from_stream`,
   Bun의 스트림 본문 쪽). handler가 돌려준 응답의 머리를 쓴 뒤, 서버가 그 연결의 fiber에서 함수를 부른다. Go처럼
   handler 안에서 `w`에 쓰는 꼴은 `serve_parallel`의 스레드 경계(응답을 복사해 돌려준다)와 맞지 않는다.
   `serve_parallel`에서도 stream 함수는 서버 스레드의 연결 fiber에서 돈다(클로저가 잡은 것은 복사된다).
2. HTTP/1.1이면 `Transfer-Encoding: chunked`, `write`마다 청크 하나를 `write_timeout` 안에 쓴다(버퍼 없음, 곧 나간다).
   빈 `write`는 건너뛴다(빈 청크는 끝 표시다). 함수가 끝나면 `0\r\n\r\n`을 쓰고 keep-alive를 잇는다. HTTP/1.0이면
   길이 없이 쓰고 연결을 닫는다. HEAD는 머리만 쓰고 함수를 부르지 않는다. 204 · 205 · 304와 `body`가 함께 있으면 handler
   오류(500)다.
3. 함수가 오류를 내면 끝 청크 없이 연결을 닫는다(클라이언트가 잘림을 안다). 클라이언트가 끊어 `write`가 실패한 것은
   로그에 쓰지 않고, 그 밖의 오류는 쓴다.
4. SSE는 `http_server.events(fn)`: `Content-Type: text/event-stream`, `Cache-Control: no-cache`,
   `X-Accel-Buffering: no`(nginx 버퍼링 끔)를 단 스트림 응답이다. `Stream`에 `event(data)`, `event(Event{event, data, id,
   retry})`, `comment(text)`를 둔다. data의 줄바꿈(`\r\n`, `\r`, `\n`)은 줄마다 `data:`로 나누고, event · id에 줄바꿈이나
   NUL이 있거나 retry가 음수면 `error.InvalidArgument`다(panic이 아니다: stream 함수는 `serve_parallel`에서도 서버
   스레드에서 돌아 panic이 서버를 끝내고, id는 DB나 입력에서 오기 쉽다). 재연결의 `Last-Event-ID`는 `req.header('last-event-id')`로 읽는다. keep-alive ping은
   `comment('')`를 주기적으로 쓴다(자동 타이머는 두지 않는다: fiber 하나가 이벤트 대기와 ping을 함께 하려면
   `time.await_timeout`으로 기다리면 된다).
5. 업그레이드는 낮은 층 `Response.takeover ?Func[fn(net.Conn, []byte) -> !void]`(Go `Hijack`, Node `upgrade` 이벤트):
   status는 101이고 `Upgrade` 헤더가 있어야 하며(101은 takeover와만), HTTP/1.0 요청이면 400으로 바꾼다. 서버는 머리를 쓴 뒤 연결과 이미 읽은 바이트를 넘기고 그 연결에서
   손을 뗀다. 연결은 `net.Conn.take()`(새 값으로 소켓을 옮기고 원래 것은 닫힌 상태)로 뺀다.
6. WebSocket은 `websocket.upgrade(req, fn(&&WebSocket) -> !void)`(axum `on_upgrade`, Bun `server.upgrade` 꼴). 요청을
   검사해(GET, `Upgrade: websocket`, `Connection`의 upgrade, Version 13, 16바이트 base64 key) 아니면 400(버전이 다르면
   426과 `Sec-WebSocket-Version: 13`)을, 맞으면 101과 takeover를 돌려준다. 같은 `WebSocket` 타입이 서버 역할을 한다:
   보내는 프레임은 마스킹하지 않고, 받는 프레임은 마스킹돼 있어야 한다(아니면 1002). 서브프로토콜은
   `UpgradeOptions.protocols`에서 클라이언트가 낸 것 중 첫 일치를 고른다. `Origin`이 있으면 그 호스트(와 포트)가
   `Host`와 같아야 하고 아니면 403이다(cross-site WebSocket hijacking, Go `nhooyr`의 기본과 같다). `Host`에 포트가
   없으면 두 scheme을 다 받는다(앞의 프록시가 TLS를 한다). `UpgradeOptions.origins`로 다른 출처를 연다. 서버 쪽
   `send`는 `write_timeout`(30초) 안에 쓴다. handler 오류는 연결이 이미 끝났고 연결 오류(`Closed` · `Protocol` ·
   `TooLarge` · `TimedOut` · `ConnectionReset` · `BrokenPipe`)일 때만 삼키고, 나머지는 1011로 닫고 로그에 남긴다. 의존 방향은 `websocket` → `http_server`다
   (`http_server`가 `tls` · `url`을 끌어오지 않게).
7. 긴 연결도 `max_connections`에 들고, 서버를 멈추면 `shutdown_timeout` 뒤 그 fiber가 취소된다. `idle_timeout`은 걸지
   않는다(WebSocket은 `set_timeout`, SSE는 쓰기 실패로 끊김을 안다). SSE는 `Stream.stopping()`으로 먼저 끝낼 수 있다.
   멈출 때 열린 WebSocket은 1001로 닫는다(2027-01-02). `recv`가 소켓에서 기다리는 fiber를 깨우는 대신, 멈추는 쪽이
   close 프레임을 보내고 클라이언트의 답이 그 `recv`를 깨운다(Go `Server.RegisterOnShutdown`과 같은 꼴):
   - takeover 함수는 셋째 인자 `Takeover`(`stopping()`, `on_stop(fn)`)를 받는다. 서버는 멈출 때 등록된 함수마다 따로
     fiber를 띄운다(하나가 쓰기에서 기다려도 다른 것과 `cancel_after`를 막지 않게). takeover가 끝나면 지운다.
   - 핸들러가 `&&WebSocket`을 내내 빌리고 있어 다른 fiber는 그 값에 `&&` 메서드를 못 부른다(실행 시 빌림 검사). 그래서
     소켓과 공유 표시(`writing` · `going` · `sent` · `done`)를 따로 힙 값 `Link`에 두고 멈춤 fiber는 그것만 만진다.
   - 다른 fiber가 프레임을 쓰는 중이면(`send` · pong이 큰 쓰기에서 기다림) `going`만 세우고, 그 쓰기가 끝난 뒤 그
     fiber가 1001을 보낸다. 프레임 중간에 끼어들지 않는다. `sent`를 쓰기 전에 세워 그 뒤 handler의 프레임이 나가지 않는다.
   - 1001 뒤 `send`의 `error.Closed`로 끝난 handler는 실패로 보지 않고(로그 없음) 클라이언트의 답을 2초까지 기다린다.
8. 하지 않는 것: 요청 본문 스트리밍(chunked 요청은 여전히 501), 응답 압축, HTTP/2.
9. `recv`의 자동 pong은 `recv` 대기와 따로 2초다(대기가 이미 지났어도 버퍼의 ping에 답하다 연결을 죽이지 않게).
