# 네트워크 계획: HTTP/1.1 서버, CoAP, CBOR

작성일 2026-12-28. 상태: 구현 끝남(2026-12-29). 0단계는 끝났다(2026-12-29). 1단계 `serve`도 끝났다(2026-12-29, `docs/decisions/project_http_server.md`). 2단계 `serve_parallel`과 3단계 `net` UDP도 끝났다(3단계는 Windows에서도 확인). 4단계 CBOR도 끝났다(`docs/decisions/project_cbor.md`). 5단계 CoAP 코덱 · 클라이언트도 끝났다(`docs/decisions/project_coap.md`). 6단계 CoAP 서버도 끝났다. 7단계 확장도 끝났다. 8단계 게이트웨이 예제(`examples/sensor_gateway.cy`)도 끝나 계획을 모두 마쳤다.

## 1. 목표와 정해진 것

UDP 위의 CoAP와 TCP 위의 HTTP/1.1을 std로 지원한다. 사용자가 정한 것(2026-12-28):

- 신뢰하는 내부망이 우선이다. CoAP는 NoSec만 하고, DTLS · OSCORE · TLS 서버는 범위 밖이다.
- CoAP는 클라이언트와 서버를 모두 구현한다.
- HTTP 서버는 두 동시성 모델을 모두 지원하고, 각 모델의 장점이 드러나게 설계한다. 두 모델은 `serve`(fiber)와
  `serve_parallel`(요청마다 스레드)이다(8절).
- HTTP를 먼저 구현하고 CoAP로 간다. 둘의 중요도는 같다.
- CoAP를 구현할 때 CBOR(RFC 8949)도 std 모듈로 함께 구현한다.

RFC 7252 9절은 NoSec과 RawPublicKey를 모두 필수로 둔다. 따라서 이 구현은 표준을 다 따르지 않으며, 매뉴얼에 적는다.

앞선 문서: `project_http_server_compare.md`(언어 비교), `project_backend_server.md`(배치 전제), `project_net_unix_udp.md`,
`project_io_blocking_model.md`. 이 계획은 비교 문서의 D(모드 옵션 하나)를 3절의 설계로 바꾼다.

## 2. 측정과 확인 (2026-12-28)

벤치 코드는 `src/test/bench/http_server/`에 있다. 재는 법과 한계는 그 폴더의 `README.md`를 본다. 세 서버가 요청을 읽는
코드와 핸들러를 함께 쓰고, 연결과 핸들러가 도는 자리만 다르다. macOS, 10코어, ReleaseSafe, 5회의 중앙값이다.

| 모델 | 바로 답함 | 요청당 서버 CPU | 약 1 ms 계산 | 10 ms 기다림 | 유휴 연결 400개일 때 새 요청 |
| --- | --- | --- | --- | --- | --- |
| A. 연결마다 fiber, 한 스레드(`fiber.cy`) | 91,156/s | 9.7 us | 641/s | 4,931/s | 0.45 ms |
| B. 연결마다 `spawn`(`thread.cy`) | 81,307/s | 22.8 us | 5,294/s | 4,651/s | 1초 안에 답 없음(5회 모두) |
| C. 연결은 fiber, 요청마다 `spawn`(`fiber_spawn.cy`) | 49,960/s | 25.3 us | 5,182/s | 4,503/s | 0.90 ms |

B의 "바로 답함"은 `ab`가 한계일 수 있다. I/O를 기다리는 핸들러에서는 처리량이 비슷하고 A가 CPU를 절반 이하로 쓴다.
B가 유휴 연결에 막히는 것은 연결마다 작업자를 하나 쥐고, 작업자가 CPU 수에 256을 더한 만큼까지만 뜨기 때문으로 본다.

설계를 바꾸는 사실:

1. 연결마다 fiber를 더하는 길이 이미 있다. `s := ^Scope.new()`를 fiber에 넘기면 도는 scope에 `start`할 수 있다. 안 된다고
   적은 문서 셋(`project_http_server_compare.md` 제약 6, `project_c10k_server_todo.md`, `project_io_blocking_model.md`)은
   `scope |s|` 블록만 본 것이다.
2. (2026-12-29 고침) `Scope.start`는 `NoCopy` 인자를 `move`로 받지 못한다('Cannot copy `Conn`: the type implements `NoCopy`.'). `^Conn`으로
   감싸면 된다.
3. (2026-12-29 풀림, `Future.outcome()`) spawn 스레드의 panic은 `await`한 쪽도 panic시킨다. future를 버리면 서버는 살지만 panic이 흔적 없이 사라진다. 상태를
   묻는 API가 없어, 지금은 panic을 500으로 바꾸거나 로그할 수 없다.
4. 버그(2026-12-29 고침): 스레드가 panic하면 그 스레드의 `net.Conn`이 닫히지 않는다. 상대는 EOF를 받지 못한다. `os.File`은
   `_fd_guard`로 이것을 막지만 `net`은 쓰지 않는다(N-257, `docs/study/repro/n257_conn_panic_leak.cy`).
5. 버그(2026-12-29 고침): IPv6 link-local에서 받은 `Datagram.host`에 zone이 없다. `fe80::1%lo0`에 보내고 받은 주소로 답하면
   `error.Unreachable`이다.
6. UDP에는 멀티캐스트 가입, 포트 공유, 잘림 표시가 없다.

CoAP의 CON 요청 · 재전송 · 피기백 ACK는 지금의 `net`만으로 프로토타입이 돌았다.

## 3. HTTP 서버 설계

모듈은 `http_server`다. 클라이언트만 쓰는 스크립트가 서버를 싣지 않는다. 파서는 Cyber로 쓴다.

모델 B는 택하지 않는다. C가 B의 장점(여러 코어, panic 격리)을 가지면서 유휴 연결에 막히지 않고, 격리 단위도 연결이
아니라 요청이다. 두 모델은 A와 C다. 연결 층(accept, 파싱, keep-alive, 한도, 종료)은 fiber로 하나만 만들고 핸들러를
부르는 자리만 다르다.

| | `serve` (A) | `serve_parallel` (C) |
| --- | --- | --- |
| 장점 | 메모리 안 상태를 잠금 없이 공유, 가장 작은 지연 | 여러 코어, 요청 단위 panic 격리(500), 요청이 끝나면 힙 회수 |
| 핸들러 타입 | `Func[fn(&Request) -> !Response]`: 상태를 캡처한 클로저도 된다 | `fn(&Request) -> !Response`: 캡처가 없어 상태 공유를 컴파일러가 막는다 |
| 약점 | 오래 계산하면 모든 연결이 기다리고, panic이 서버를 끝낸다 | 요청과 응답을 스레드 사이에서 복사한다 |
| 맞는 일 | 게이트웨이, 캐시, 카운터, I/O를 기다리는 API | 계산, 변환, 믿기 어려운 핸들러 |

옵션 하나로 고르지 않고 함수를 둘로 두는 이유는 핸들러 타입이 달라서다. 캡처가 없는 함수는 두 쪽에 그대로 쓸 수 있어
모드를 바꿔도 코드가 같다.

```cy
hits := ^Counter{n: 0}
http_server.serve(l, fn(req &Request) -> !Response:
    hits.n += 1
    return http_server.text('%{hits.n}')
, {})!

http_server.serve_parallel(l, resize_image, {})!
```

위는 모양을 보이는 예시다. 람다를 인자로 쓰는 문법은 구현 때 맞춘다.

- `Request`: `method`, `path`, `query`, `headers`(소문자 이름), `body`. `Response`: `status`, `headers`, `body`.
  도우미는 `text` · `json` · `redirect`다.
- 핸들러의 오류와 C의 panic은 500으로 답하고 stderr에 적는다. 응답에는 내용을 싣지 않는다.
- 한도는 기본으로 켠다: 머리 크기, 본문 크기, 머리 읽기 시간, 유휴 시간, 쓰기 시간, 동시 연결 수. C는 동시에 도는
  요청 수도 제한하고 넘으면 503이다. 숫자는 1단계에서 정한다.
- 요청 밀수를 막는다: `Content-Length`와 `Transfer-Encoding`이 함께 있거나, 길이가 서로 다르게 겹치거나, 헤더 이름
  뒤에 빈칸이 있으면 400으로 답하고 연결을 닫는다.
- HTTP/1.0은 `Connection: keep-alive`가 있을 때만 연결을 유지한다. 프로토타입이 이것을 빠뜨려 `ab`가 멈췄다.
- 종료: 멈추라는 신호를 받으면 listener를 닫고, 진행 중인 요청을 시간 제한까지 기다린다. `os.trap`과 잇는다.
- 1차에서 뺀다: 라우터, 스트리밍 응답(SSE), chunked 요청 본문(501), WebSocket, 정적 파일.

## 4. `net` 보강

- (됨, 2026-12-29, `os._socket_guard`) `net.Conn` · `Listener` · `UdpSocket`에 `_fd_guard`를 단다. `@send`는 `_fd_guard_for`를 쓴다. Windows의 `SOCKET`은
  `closesocket`으로 닫아야 하므로 guard에 종류가 필요하다.
- (됨, 2026-12-29) `udp_bind(host, port, opts)`: 포트 공유 옵션을 둔다.
- (됨, 2026-12-29, 보내는 설정은 `set_multicast`) `sock.join_group(group, iface)` · `leave_group`. 보낼 인터페이스 · TTL(hop limit) · loopback 설정을 둔다.
- (됨, 2026-12-29) `Datagram`에 `truncated`와 받은 목적지가 멀티캐스트인지를 더한다. CoAP 서버는 멀티캐스트 요청에 RST를 보내면 안
  되므로(RFC 7252 8.1) 목적지를 알아야 한다. `recvmsg` · `WSARecvMsg`로 바꾸는 일이다.
- (됨, 2026-12-29) `Datagram.host`에 zone을 붙인다. `is_name`이 `fe80::1%en0`을 이름으로 보아 fiber에서 작업자로 넘기는 것도 고친다.
- (됨, 2026-12-29) `listen`의 backlog 128을 키운다.

## 5. CoAP 설계

모듈은 `coap` 하나다. 안을 세 층으로 나눈다.

1. 코덱: `Message`를 바이트로 쓰고 읽는 순수 함수. 소켓을 모른다. 모르는 critical 옵션은 요청이면 4.02다.
2. 메시지 층: CON 재전송, ACK · RST, Message ID, 중복 제거.
3. 요청 층: 클라이언트와 서버, token 맞추기.

| 값(RFC 7252 4.8) | |
| --- | --- |
| `ACK_TIMEOUT` · `ACK_RANDOM_FACTOR` · `MAX_RETRANSMIT` | 2초 · 1.5 · 4 |
| `NSTART` | 1(상대마다 동시에 하나) |
| `EXCHANGE_LIFETIME` · `NON_LIFETIME` | 247초 · 145초 |
| 메시지 · payload 권장 상한 | 1152 · 1024바이트 |
| 포트 · 그룹 | 5683, `224.0.1.187`, `FF02::FD` · `FF05::FD` |

```cy
res := coap.get('coap://192.168.1.20/sensors/temp', {timeout: time.seconds(10)})!
print(res.text()!)

sock := net.udp_bind('192.168.1.10', coap.port)!
coap.serve(&sock, handle, {})!
```

- 클라이언트: `get` · `request`는 `http`와 같은 꼴이다. 4.xx · 5.xx도 `Response`이고 답이 없을 때만 오류다. 여러 요청과
  Observe에는 소켓 하나를 쥐는 `Client`를 쓴다. token은 `random.secure_bytes`로 만든다.
- 서버: 소켓 하나를 fiber가 읽고 요청마다 fiber를 띄운다. HTTP의 `serve`와 같이 상태를 캡처한 핸들러를 받는다. 답이
  늦으면 빈 ACK를 먼저 보내고 CON으로 따로 답한다.
- 중복 제거: (주소, 포트, Message ID)로 `EXCHANGE_LIFETIME` 동안 응답을 기억한다. 메모리가 끝없이 늘지 않게 개수를
  제한한다.
- 멀티캐스트: 요청은 NON만 쓴다. 클라이언트는 token만 맞춰 여러 응답을 모으고, 서버는 0 ~ 5초(`DEFAULT_LEISURE`) 안의
  무작위 시간 뒤에 답한다.
- ICMP 오류는 무시한다. 원래 데이터그램을 확인할 수 없으면 무시하라는 것이 RFC 4.2절이다.
- 병렬 핸들러(`serve_parallel`)는 HTTP에서 먼저 굳힌 뒤 필요하면 더한다.

## 6. CBOR 설계

모듈은 `cbor`다(RFC 8949). CoAP에서 흔한 payload 형식이지만 `coap`에 묶지 않고 혼자서도 쓴다. 소켓을 모르는 순수
함수이고, `coap`이 `cbor`를 부른다. 구현했고 결정은 `docs/decisions/project_cbor.md`에 있다. 아래는 초안이고, 구현 전에 Rust · Zig · Nim · Python의 CBOR 라이브러리와 비교해
굳힌다.

- API는 `json`과 같은 꼴로 맞춘다: `parse` · `encode` · `decode[T]` · `from` · `to`와 `Diag`. `Diag`는 줄 · 칸 대신
  바이트 위치를 준다. 구조체를 옮기는 규칙(기본값, 옵션, enum, choice)도 `json`과 같게 한다.
- `Value`는 `json.Value`를 함께 쓰지 않고 따로 둔다. JSON에 없는 바이트열, 태그, `undefined`, simple 값이 있고, 맵의
  키가 문자열이 아닐 수 있다. 센서 쪽 형식은 정수 키를 흔히 쓴다(SenML의 CBOR 표현, RFC 8428).
- 정수는 -2^64 ~ 2^64-1이라 `int`를 넘는다. 넘는 값을 잃지 않고 담을 case를 두고, 조용히 `float`으로 바꾸지 않는다.
- 읽기: 길이를 미리 적지 않은(indefinite-length) 문자열 · 배열 · 맵과 반정밀도 실수도 읽는다. Cyber에 `f16`
  타입이 없으므로 비트에서 `float`으로 직접 바꾼다. 모르는 태그는 버리지 않고 번호와 값을 돌려준다.
- 쓰기: 항상 가장 짧은 꼴과 정해진 길이로 쓴다. 맵의 키까지 정렬하는 결정적 인코딩(RFC 8949 4.2절)은 옵션으로 둔다.
- 믿지 않는 입력: 중첩 깊이를 제한하고, 머리에 적힌 길이를 남은 입력과 견준 뒤에만 메모리를 잡는다. 몇 바이트짜리
  입력이 큰 할당을 일으키면 안 된다. 잘린 입력, 뒤에 남은 바이트, 겹친 키, UTF-8이 아닌 문자열은 오류다.
- CoAP와 잇기: `res.cbor[T]()`처럼 응답을 바로 읽고, 보낼 때 Content-Format 60(`application/cbor`)을 붙이는 도우미를
  둔다. 이름은 구현 때 정한다.
- 1차에서 뺀다: CDDL(RFC 8610), COSE(RFC 9052), CBOR Sequence(RFC 8742), SenML 전용 타입. 날짜 · bignum 태그는 번호와
  값으로만 준다.

## 7. 단계

| 단계 | 하는 일 | 앞선 단계 |
| --- | --- | --- |
| 0. 기반(끝남, 2026-12-29) | 소켓의 `_fd_guard`(2절 4번), panic을 값으로 받는 `Future` API, `Scope.start`의 `NoCopy` `move`, 문서 셋 정정 | 없음 |
| 1. HTTP `serve`(끝남, 2026-12-29) | 파서, 연결 층, 한도, 종료, fiber 모델 | 0 |
| 2. HTTP `serve_parallel`(끝남, 2026-12-29) | 요청마다 `spawn`, panic을 500으로, 동시 요청 한도 | 1 |
| 3. `net` UDP(끝남, 2026-12-29, Windows에서도 확인) | 4절의 나머지 | 없음 |
| 4. CBOR(끝남, 2026-12-29) | 6절의 `cbor` 모듈 | 없음 |
| 5. CoAP 코덱 · 클라이언트(끝남, 2026-12-29, Block2 받기 포함) | 코덱, 재전송, `get` · `request` · `Client`, CBOR payload 도우미 | 4 |
| 6. CoAP 서버(끝남, 2026-12-29, 보내는 Block2 포함) | 중복 제거, 따로 보내는 응답, 멀티캐스트, `/.well-known/core`(RFC 6690) | 3, 5 |
| 7. CoAP 확장(끝남, 2026-12-29) | Observe(RFC 7641), Block1(RFC 7959) | 6 |
| 8. 묶는 예제(끝남, 2026-12-29, `examples/sensor_gateway.cy`) | CoAP 센서 값(CBOR)을 모아 HTTP(JSON)로 내는 게이트웨이. `serve`의 공유 상태를 보여 준다 | 2, 6 |

표의 순서대로 한다. HTTP(0 → 1 → 2)를 마친 뒤 CoAP와 CBOR(3 → 4 → 5 → 6 → 7)로 가고, 8단계에서 둘을
잇는다. HTTP에서 굳힌
한도, 종료, 핸들러의 꼴을 CoAP 서버가 따른다.

단계마다 하는 검증:

- behavior 테스트는 loopback만 쓰고 인터넷과 고정 포트를 쓰지 않는다.
- HTTP: 한 바이트씩 오는 요청, 한 번에 온 요청 둘, 밀수 꼴, 한도 초과, 핸들러 panic, 종료 중 요청. curl · `ab` · nginx
  뒤에서 확인한다. 구현한 `serve` · `serve_parallel`을 같은 벤치에 더해 프로토타입과 견준다.
- CoAP: 코덱 왕복과 잘린 입력 퍼징, 데이터그램을 버리고 겹치고 순서를 바꾸는 가짜 상대, 다른 구현(libcoap 또는
  aiocoap)과의 상호 운용.
- CBOR: RFC 8949 부록 A의 예제 전부와 부록 F의 잘못된 입력, 왕복과 잘린 입력 퍼징, 다른 구현(Python `cbor2`)과의 비교.
- 멀티캐스트 · zone · 소켓 옵션은 플랫폼마다 달라 Linux와 Windows에서도 돌린다(`task vm:test`).
- 다른 프로젝트 규칙(서브에이전트 리뷰, `task verify`, 매뉴얼 · 릴리스 노트, tars-agent 문서)은 `CLAUDE.md`를 따른다.
- 새 모듈 `coap`과 `cbor`는 구현 전에 Rust · Zig · Nim · Python의 라이브러리와 비교한다.

## 8. 결정 (2026-12-28, 사용자)

- [x] HTTP의 두 모델은 A(연결마다 fiber)와 C(연결은 fiber, 요청마다 `spawn`)다. B(연결마다 `spawn`)는 하지 않는다.
  유휴 연결이 많을 때 새 연결에 답하지 못하는 것은 지금의 웹에서 치명적이다.
- [x] 이름은 `http_server.serve`(A)와 `http_server.serve_parallel`(C)이다.
- [x] HTTP를 먼저 하고 CoAP로 간다. 중요도의 차이가 아니라 순서일 뿐이다. 둘 다 중요하고, CoAP 클라이언트와 서버까지가
  이 계획의 범위다.
- [x] CoAP를 구현할 때 CBOR도 함께 구현한다.
- [x] panic을 값으로 받는 API는 `fut.outcome() -> Outcome[T]`(`.done` · `.panicked` · `.cancelled`)다(2026-12-29).
  오류 꼴(`await_catch`)은 panic 문구를 잃고 `!T` 함수에서 `!!`가 겹쳐 버렸다.

구현하며 정할 것: 한도의 기본 숫자, 라우터를 std에 둘지.
