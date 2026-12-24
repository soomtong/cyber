# `http`의 프록시

상태: 구현(2026-12-08). API 빈틈 3순위(`project_std_gap_js_numpy.md`)의 첫째. 사용자: "API 빈틈 3순위 진행해", 순서는
"작은 것부터"(프록시 → `os.watch` → TOML).

## 비교

| | 기본 | 요청별 지정 | 끄기 | `NO_PROXY` | loopback |
| --- | --- | --- | --- | --- | --- |
| curl | `http_proxy`(소문자만) · `HTTPS_PROXY` · `ALL_PROXY` | `-x url` | `-x ''`, `--noproxy` | 도메인 · `*` · CIDR(7.86) | 프록시로 감 |
| Python `requests` | 환경(`trust_env`) | `proxies={'https': url}` | `trust_env=False` | 도메인 · CIDR | 프록시로 감 |
| Go `net/http` | `ProxyFromEnvironment` | `Transport.Proxy` | `Proxy: nil` | 도메인 · CIDR · `:port` | 안 감 |
| Rust `reqwest` | 환경 | `Proxy::all(url)` | `.no_proxy()` | 도메인 · CIDR | 프록시로 감 |
| Node `fetch` | 안 읽음(22.x, `NODE_USE_ENV_PROXY`는 24) | `undici` `ProxyAgent` | | | |
| Zig `std.http.Client` | 안 읽음, `initDefaultProxies`로 클라이언트 전체 | 없음 | | 없음 | |
| Nim `httpclient` | 안 읽음 | `newProxy(url)` | | 없음 | |

다른 도구와 언어(curl · Python · Go · Rust)는 환경을 기본으로 읽는다. 사내망에서 도는 스크립트가 코드 수정 없이 프록시를
타야 하므로 같은 기본을 고른다.

## 결정

1. 기본은 환경 변수다. `https_proxy` · `HTTPS_PROXY`(https), `http_proxy`(http), `all_proxy` · `ALL_PROXY`(둘 다)를
   읽는다. 소문자가 먼저다(curl · Python). 대문자 `HTTP_PROXY`는 읽지 않는다. CGI가 요청 헤더 `Proxy`를 `HTTP_PROXY`로
   두기 때문이다(httpoxy, CVE-2016-5385). curl과 같은 선택이고, Go는 `REQUEST_METHOD`가 있을 때만 무시한다.
2. 요청별 지정은 `Options.proxy ?str = none`이다. `none`은 환경을 따르고, URL은 그 요청의 프록시가 되고, `''`는 프록시
   없이 보낸다(curl `-x ''`와 같음). 종류를 열거형으로 두는 안도 있었으나 `''`가 curl 관례이고 필드 하나로 끝난다.
3. `no_proxy`는 쉼표로 나눈다. 항목은 `*`, 도메인, IPv4 주소와 블록, `:port`다. 도메인은 앞의 `.` · `*.`을 떼고 자신과
   그 아래 이름에 맞춘다. IPv6 항목은 지금 맞지 않는다(`http`가 `[::1]` URL을 아직 받지 않음).
4. `localhost` · `*.localhost` · `127.0.0.0/8` · `::1`은 환경의 프록시로 보내지 않는다(Go). 그래서 테스트용 가짜 서버로
   가는 요청이 기계의 프록시로 새지 않는다. `Options.proxy`로 준 프록시는 이 예외 없이 모든 요청을 받는다.
5. 프록시는 `http://`만 받는다. `host:port`는 `http://`로 본다(curl · Python). `https://` 프록시(프록시와 TLS)와 SOCKS는
   `error.Unsupported`다. 읽을 수 없는 값은 `error.InvalidArgument`다. 잘못된 환경 값도 요청을 실패시킨다(curl · Go와
   같음).
6. `http` 요청은 프록시에 절대 URL로 보내고(`GET http://host/path`), 그 응답이 `Response`다(407 · 502 포함). `https`는
   `CONNECT host:port` 터널을 열고 그 안에서 서버와 TLS를 맺는다. 터널 거절(2xx 아님)은 새 오류
   `HttpError.ProxyFailed`다.
7. 프록시 URL의 사용자와 암호는 percent-encoding을 푼 값으로 `Proxy-Authorization: Basic`에 넣는다(curl · Python). 대상
   URL의 사용자와 암호는 요청 줄에 넣지 않고 `Authorization`으로만 보낸다.
8. 리다이렉트는 hop마다 프록시를 다시 고른다(다른 scheme · host로 가면 다른 프록시나 직접 연결).
9. 환경은 요청마다 읽는다(`os.set_env` 뒤 요청에 바로 반영). 읽기 비용은 `get_env` 다섯 번이다.

## Zig 클라이언트 복사

Zig 0.17.1 `std.http.Client`의 프록시는 쓸 수 없다.

- `connectProxied`는 프록시의 `protocol`로 연결한다. 그래서 `http://` 프록시 너머의 `https` 요청이 터널 안에서 TLS 없이
  평문을 보낸다. `https://` 프록시면 TLS를 프록시와 맺고 SNI만 대상 이름이다.
- `CONNECT` 요청에 `Proxy-Authorization`이 없다(`connection.proxied`가 터널 연결에 서지 않음).
- 프록시가 `client.http_proxy` · `https_proxy` 필드라 클라이언트 전체에 하나다. `http.zig`는 프로세스에 클라이언트
  하나를 두고 스레드들이 함께 쓴다.
- `proxied` 연결의 요청 줄에 대상 URL의 `user:pass@`가 들어간다. `basic_authorization`은 percent-encoding을 풀지 않는다.
- `createProxyFromEnvVar`는 scheme 없는 값을 `parseAfterScheme`으로 읽어 `host:port`의 호스트를 잃는다.

`Connection.Tls.create`가 비공개라 바깥에서 터널 위 TLS를 만들 수 없다. 그래서 파일 전체를 `src/std/http_client.zig`로
복사하고, 고친 곳을 `Cyber:` 주석으로 표시했다.

- `RequestOptions.proxy`(요청별 프록시)와 `request()`의 연결 고르기, `connectTunnel`을 더했다. `connectTunnel`은 CONNECT
  응답 머리를 `HeadParser`로 읽고 2xx만 받는다. 머리 뒤에 바이트가 있으면 거절한다. 그 스트림 위에 `Tls.create`를 한다.
- `sendHead`는 요청 줄에 `user:pass@`를 넣지 않는다. `Proxy-Authorization`은 요청의 것을 쓴다.
- `http.BodyWriter.client_request`는 `std`의 `Request` 타입만 받아 `null`로 둔다. 그 때문에 본문을 보낸 연결은 풀에
  돌아가지 않는데, `http.zig`는 언제나 `keep_alive = false`라 영향이 없다.
- 파일 끝의 `test` 블록은 지웠다(behavior 테스트 빌드에 끼었다).
- `connectTcpOptions`의 `host.connect`를 `connectHost`로 바꿨다(2026-12-08, findings N-4). Zig에서는 태스크 경주와
  취소가 남긴 신호가 `connect` 재호출을 `EISCONN` abort로 만들었다. `connectHost`는 POSIX에서 주소를 차례로 non-blocking
  연결하고, `EINTR`이나 진행 중이면 poll + `SO_ERROR`로 확인한다. 연결 대기는 100 ms마다 취소를 본다.

Zig를 올릴 때 이 파일을 새 `Client.zig`에 다시 맞춘다. `Cyber:` 주석이 있는 곳이 다시 넣을 곳이다. Zig가 프록시를 고치면
복사를 없앤다.

## 리뷰 반영 (Fable)

- 끊긴 요청의 연결이 풀로 돌아갔다(프록시 없이도 있던 버그). `keep_alive = false`는 응답 머리를 받은 뒤에만 연결을
  닫는다. 그래서 본문을 보내다 시간 제한으로 끊긴 요청의 연결이 free 풀에 남았고, 같은 host:port로 가는 다음 요청이 앞
  요청의 본문 뒤에 쓰였다. 프록시를 거치면 모든 `http` 호스트가 프록시 host:port 하나를 풀 키로 나눈다. 이때는 b로 가는
  요청의 `Authorization`이 a 서버의 본문으로 갔다. 이제 `requestInner`가 `request()` 직후 `closing = true`로 둔다.
- 본문이 붙은 407 · 403 `CONNECT` 응답이 `BadResponse`였다. 머리 뒤 바이트 검사가 상태 검사보다 앞에 있었다. 이제 상태를
  먼저 본다.
- `no_proxy`는 끝의 `.`을 호스트와 항목에서 뗀다(curl · Go). 주소인 호스트는 주소와 블록하고만 맞춘다. 전에는 `0.0.1`이
  `10.0.0.1`의 접미사로 맞았다.
- 프록시의 `ConnectionRefused` 등이 서버의 것과 구분되지 않는다는 것을 매뉴얼에 적었다.

## 시험

- `src/test/modules/http_proxy.cy`는 가짜 프록시(`net.listen`)로 다음을 본다.
  - 요청 줄, `Host`, `Proxy-Authorization`(percent 풀기)
  - `CONNECT` 줄과 407 → `ProxyFailed`, 터널 뒤 TLS 실패 → `TlsFailed`
  - 지원 안 하는 scheme
  - 환경의 `http_proxy`와 loopback 예외, `proxy=''`
  - 리다이렉트 hop의 다시 고르기
  - `no_proxy` 꼴 여덟 가지(`.invalid` 이름의 `HostNotFound` 대 없는 프록시의 `ConnectionRefused`로 구분)
- 손 시험(2026-12-08, macOS)은 Python으로 만든 인증 프록시를 거쳐 했다. `https://example.com`(터널 + TLS),
  `http://example.com`, `http` → `https` 리다이렉트, `HTTPS_PROXY` 환경, fiber 안 요청, 답하지 않는 프록시의
  `timeout`(300 ms에 `TimedOut`)을 보았다.
- Windows PC(2026-12-08)에서 `http_proxy.cy`가 통과했다. Windows 환경 변수는 이름의 대소문자를 가리지 않아
  `https_proxy`와 `HTTPS_PROXY`가 한 변수다(대문자 `HTTP_PROXY`도 `http_proxy`로 읽힌다, Go도 같다). 그래서 그 두 사례는
  Windows에서 건너뛴다. Windows는 닫힌 `127.0.0.1` 포트를 약 2초 뒤에 거부해 그 사례의 제한을 5초로 늘렸다.

## 남은 것

- `https://` 프록시, SOCKS5(`socks5h://`).
- `no_proxy`의 IPv6 항목.
- macOS · Windows 시스템 프록시 설정(PAC, `scutil --proxy`, WinINET)은 읽지 않는다. 환경 변수만 읽는다.
- 사용자가 `Options.headers`에 준 `Proxy-Authorization`은 전처럼 대상 서버로 가는 헤더로 다룬다. 프록시 인증은 프록시
  URL로 한다.
