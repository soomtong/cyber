# `coap` 모듈 (RFC 7252)

2026-12-29. 네트워크 계획(`docs/specs/2026-12-28-networking-plan.md`) 5단계: 코덱과 클라이언트. 구현 `src/std/coap.cy`, 시험
`modules/coap.cy`(코덱) · `modules/coap_client.cy`(가짜 서버).

## 비교

aiocoap과 libcoap은 띄워서, 나머지는 소스로 확인했다(2026-12-29).

| | aiocoap | coap(Rust) | go-coap | libcoap | Cyber |
| --- | --- | --- | --- | --- | --- |
| 4.xx | 응답 | 응답 | 응답 | 응답 | 응답 |
| 전체 시간 제한 | 없음 | 없음 | ctx | 인자, CLI 90초 | 93초 |
| RST | 따로 오류 | 시간 초과 | 따로 오류 | 따로 이유 | `error.Reset` |
| token | 난수에서 시작하는 카운터 | 빈 값 | 난수 8바이트 | 카운터 | 난수 8바이트 |
| 보낸 주소 확인 | 예 | 아니요 | 연결 단위 | 세션 단위 | 예 |
| Block2 모으기 | 자동 | 자동 | 자동 | 플래그 | 자동 |

## 결정

- API는 `http`와 같은 꼴이다. `status`는 2.05를 205로 쓴다. HTTP를 아는 사람이 그대로 읽고, `Message.code`도 같은 꼴이다.
- Block2 받기를 7단계에서 5단계로 당겼다. aiocoap 서버는 Block2 없는 GET에 오류 없이 앞 1024바이트만 준다. 모으지
  않으면 잘린 데이터를 성공으로 안다. ETag가 바뀌거나 번호가 이어지지 않으면 `error.BadResponse`다. 요청 옵션에
  `Block2`를 직접 넣으면 모으지 않고 그 블록만 준다.
- 기본 시간 제한은 93초(`MAX_TRANSMIT_WAIT`)다. `http`의 기본은 제한이 없지만, CoAP는 빈 ACK 뒤에 서버가 죽으면 알
  길이 없어 영원히 기다린다.
- 응답은 주소, 포트, token을 맞추고, ACK와 RST는 Message ID도 맞춘다. NoSec에서는 token이 위조를 막는 유일한 수단이라
  8바이트 난수를 쓴다.
- 읽을 수 없는 데이터그램은 그것만 버린다. CON이면 RST로 답한다. 요청을 취소하지 않는다.
- 겹친 CON 응답에는 다시 ACK한다. 최근 16개의 ID를 기억한다. 한 번 쓰는 `get`은 소켓을 닫아 그러지 못한다(RFC 5.3.2가
  허용).
- 재전송의 무작위 시간은 `random.secure_int`에서 얻는다. 프로그램이 `random.seed`로 정한 수열을 바꾸지 않는다.
- 요청은 `Client`마다 하나씩 나간다(`NSTART` 1). `&&Client`를 받으므로 두 fiber가 함께 쓸 수 없다.

- 소켓 하나로 65536번 보내면 새 포트로 바꾼다. 서버는 247초 안에 다시 온 Message ID를 사본으로 보고 옛 답을 준다.
- 서버 주소는 `net.resolve(host, {zone: true})`의 꼴로 둔다. 받은 `Datagram.host`와 글자로 견주기 때문이다.
- 이어지는 블록 요청에는 payload가 없다. `FETCH`도 같다(aiocoap과 libcoap의 기본과 같음).
- 모르는 critical 옵션이 든 응답은 `error.BadResponse`지만, 요청이 직접 보낸 옵션은 아는 것으로 본다. libcoap은 거절한
  옵션을 4.02에 되돌려 넣는다.

## 남긴 것

- Observe를 더할 때 `exchange`를 token별로 나누는 층이 필요하다. 지금은 기다리지 않는 CON에 RST를 보내서, 같은
  `Client`로 관찰과 요청을 함께 하면 알림이 취소된다.
- 6단계 서버, 7단계 Observe와 Block1. 1024바이트가 넘는 요청 payload는 `error.TooLarge`다.
- 멀티캐스트 요청은 여러 응답을 받아야 해서 `error.Unsupported`다.
- 이름은 첫 주소만 쓴다. UDP는 듣는 쪽이 없다는 것을 알려 주지 않아 다음 주소로 넘어갈 때를 알 수 없다.
