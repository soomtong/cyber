# 표준 모듈 `websocket` (2027-01-01)

계획 `docs/specs/2026-12-31-std-node-bun-plan.md` 4.6. RFC 6455 클라이언트. `net.connect` 위 순수 Cyber이고, `wss://`는
`tls` 세션을 `postgres`와 같은 꼴(소켓 + 세션 + 평문 버퍼)로 얹는다. 서버 쪽은 백엔드 트랙(`http_server`의 Upgrade)에서
다룬다.

## 비교

| | 모양 | 받기 | ping | 닫기 | 크기 상한 |
| --- | --- | --- | --- | --- | --- |
| 브라우저 · Node · Bun `WebSocket` | 이벤트(`onmessage`) | 콜백 | 자동 pong, 보내기 없음 | `close(code, reason)`, `onclose`의 code | 없음(Bun은 설정) |
| Python `websockets.sync.client` | `connect(uri)` 문맥 관리자 | `recv()`, 닫히면 `ConnectionClosed` 예외 | `ping()`이 대기 객체 | `close()`, `close_code` | `max_size` 1 MiB |
| Go `nhooyr.io/websocket` | `Dial(ctx, url)` | `Read(ctx)` (타입, 바이트) | `Ping(ctx)` | `Close(code, reason)`, `CloseStatus(err)` | `SetReadLimit` 32 KiB |
| Rust `tungstenite` | `connect(url)` | `read()` → `Message` enum(Close 포함) | 자동 pong | `close(frame)` | 64 MiB |
| Zig · Nim std | 없음(Nim은 패키지) | | | | |

## 정한 것

1. 이벤트 대신 `recv()`로 당겨 받는다(Python · Go 꼴). fiber가 기다리면 다른 fiber는 돈다. `recv() -> Error!?Message`는
   서버가 close 프레임으로 닫으면 `none`이라 `while ws.recv()! |msg|:`로 끝까지 읽는다. 코드와 이유는 `close_code()` ·
   `close_reason()`. close 프레임 없이 끊기면 `error.Closed`이고 코드는 1006이다.
2. `send(str)`는 텍스트, `send(bytes)`는 바이너리다. 텍스트가 UTF-8이 아니면 panic이다(프로그램 잘못). 메시지는 조각내지
   않고 한 프레임으로 보낸다. 마스킹 키는 프레임마다 `random.secure_bytes(4)`다(RFC 6455 10.3, 캐시 오염 공격).
3. 받을 때 지키는 것: 서버의 마스킹 · RSV 비트 · 모르는 opcode · 조각난 제어 프레임 · 126바이트 넘는 제어 프레임 ·
   시작 없는 continuation · 조각 중 새 데이터 프레임은 1002로 닫고 `error.Protocol`. UTF-8이 아닌 텍스트와 close 이유는
   1007. `max_message`(기본 16 MiB, Python 1 MiB와 Rust 64 MiB 사이)를 넘는 메시지는 버퍼를 잡기 전에 1009로 닫고
   `error.TooLarge`. 64비트 길이의 최상위 비트도 막는다.
4. ping은 `recv`가 자동으로 pong하고, pong은 버린다. `ping()`은 보내기만 한다.
5. `close(code, reason)`은 1000이나 3000~4999만 받는다(1001~1015는 끝점의 상태용이라 스크립트가 보낼 일이 없다).
   close 프레임을 보낸 뒤 서버의 close를 2초까지 기다리며 데이터 프레임은 버린다. 받은 close는 코드를 그대로 돌려준다.
   1005 · 1006 · 1015 같은 전선에 오면 안 되는 코드와 정의 안 된 범위는 1002다.
6. 핸드셰이크: `Sec-WebSocket-Key`는 보안 난수 16바이트. 101 · `Upgrade: websocket` · `Connection`의 upgrade 토큰 ·
   `Sec-WebSocket-Accept` · 요청하지 않은 서브프로토콜과 확장 거부를 본다. 응답 머리는 16 KiB까지. 머리 뒤에 같이 온
   바이트는 첫 프레임으로 읽는다. 실패 이유는 `Diag.msg`(`The server answered 401 Unauthorized.`). 리다이렉트는 따르지
   않는다.
7. `Options.headers`는 `http.Options`처럼 `Map[str, str]`. 핸드셰이크가 쓰는 헤더(Host, Upgrade, Connection,
   Sec-WebSocket-*)와 토큰이 아닌 이름, CR · LF · NUL이 든 값은 panic이다(헤더 주입). URL의 사용자 정보는
   `Authorization: Basic`이 된다(Node `ws`와 같고, 직접 준 Authorization이 이긴다).
8. `timeout`은 연결과 핸드셰이크를 함께 잰다(기본 30초). `set_timeout`은 `recv` 한 번의 대기이고, 시간이 지나도
   연결은 그대로 쓸 수 있다. 조각 중인 메시지는 연결에 남아 다음 `recv`가 잇는다. 소켓 timeout은 읽기와 쓰기에
   함께 걸리므로 쓰기 앞에서 쓰기 deadline(평소 없음, 핸드셰이크와 `close`는 그 마감)으로 다시 건다.
9. permessage-deflate 같은 확장, 프록시, 서버 쪽은 하지 않는다.
10. 한 연결은 한 fiber가 쓴다. `recv`로 기다리는 fiber가 `&&WebSocket`을 잡아 다른 fiber의 `send`는 빌림 panic이다.
    읽기 · 쓰기 반쪽으로 나누는 것(Go `nhooyr`처럼 동시 Read/Write)은 수요가 보이면 한다. 지금은 `set_timeout`
    폴링이 답이다.
11. 오류(프로토콜 위반, 읽기 · 쓰기 실패, TLS 오류)는 소켓을 닫고 끝낸다. 그 뒤 `recv`는 `error.Closed`이고, `none`은
    close 프레임을 받았을 때만이다. `close_code()`는 서버가 보낸 코드라 클라이언트가 1002 등으로 닫으면 1006이다.
12. TLS close_notify와 같은 읽기에 온 평문은 버리지 않고 먼저 쓴다(서버가 close 프레임 → close_notify → FIN을 붙여
    보내는 흔한 경우). 제어 프레임은 `max_message`에 걸지 않고 125바이트 규칙만 본다. 조각 메시지의 합계는 프레임을
    버퍼링하기 전에 남은 예산으로 잰다. 핸드셰이크 버퍼는 배수로 늘리고 끝 줄 찾기는 지난 위치에서 잇는다. 서버
    문구는 80바이트, 출력 가능한 ASCII만 `Diag`에 담는다(터미널 escape 주입).
