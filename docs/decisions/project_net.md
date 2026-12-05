# `net` · `http`: 네트워크 모듈 (2026-12-04)

상태: 결정(2026-12-05, 모두 권장안). `net`은 Cyber에서 libc · `ws2_32`, `http` 모듈을 더하고 `os.fetch_url`은 없앤다.
예제는 whois, 포트 스캐너, 사이트 점검기, IP로 나라 찾기(넷 모두). 범주는 사용자 결정(2026-12-04): karan Networking.

## 계기

karan Networking 과제(FTP, 대역폭 감시, 포트 스캐너, 메일 확인, IP로 나라 찾기, whois, 시간 맞춰 사이트 점검) 가운데
std만으로 쓸 수 있는 것이 없다.

- 소켓이 없다. TCP로 연결해 쓰고 읽을 길이 없다(whois, 포트 스캐너).
- HTTP는 `os.fetch_url(url) -> str` 하나뿐이다. 상태 코드 · 헤더가 없고, 시간 제한도 없고, 실패가 오류 값이 아니라 Zig 오류다.
  사이트 점검기는 상태 코드와 걸린 시간을 봐야 한다.
- 예제의 데모(인자 없이 돌리는 모드)와 테스트는 인터넷 없이 돌아야 한다. 그러려면 같은 프로그램 안에 작은 서버(`listen` ·
  `accept`)를 띄울 수 있어야 한다.

## 비교

| 할 일 | Rust `std::net` | Go `net` · `net/http` | Python | Zig 0.17 `std.Io.net` · `std.http` | Nim `std/net` · `httpclient` |
| --- | --- | --- | --- | --- | --- |
| TCP 연결 | `TcpStream::connect("host:port")` | `net.Dial("tcp", "host:port")` | `socket.create_connection((host, port))` | `HostName.connect(io, port, .{})` | `dial(host, Port(p))` |
| 시간 제한 연결 | `connect_timeout(&addr, dur)`(주소 하나) | `DialTimeout` · `Dialer{Timeout}` | `create_connection(addr, timeout)` | `Io` 취소 | `connect(host, port, timeout)` |
| 읽기 · 쓰기 제한 | `set_read_timeout` · `set_write_timeout` | `SetDeadline`(시각) | `settimeout`(둘 다) | `Io` 취소 | `recv(size, timeout)` |
| 이름 풀기 | `ToSocketAddrs` | `LookupHost` · `LookupIP` | `getaddrinfo` | `HostName.lookup` | `getAddrInfo` |
| 서버 | `TcpListener::bind` · `accept` · `incoming` | `net.Listen` · `Accept` | `create_server` · `accept` | `IpAddress.listen` · `accept` | `bindAddr` · `listen` · `accept` |
| 빈 포트 | `bind(":0")` 뒤 `local_addr` | `Listen(":0")` 뒤 `Addr()` | `bind(('', 0))` 뒤 `getsockname` | 포트 0 | `Port(0)` 뒤 `getLocalAddr` |
| HTTP GET | 없음(ureq · reqwest) | `http.Get` → `StatusCode` · `Header` · `Body` | `urlopen` → `status` · `headers` · `read()` | `Client.fetch` → `status` | `newHttpClient().get` → `code` · `headers` · `body` |
| 4xx · 5xx | (ureq: 오류) | 오류 아님 | `HTTPError` 예외 | 오류 아님 | 오류 아님(`getContent`만 예외) |
| HTTP 시간 제한 | (ureq: `timeout`) | `Client{Timeout}` | `urlopen(timeout=)` | 없음 | `newHttpClient(timeout=)` |

## 제안

1. 새 모듈 `net`(TCP 클라이언트와 서버). 구현은 `os`처럼 Cyber에서 libc(POSIX)와 `ws2_32`(Windows)를 부른다. 연결 ·
   서버는 `NoCopy`이고 소멸자가 닫는다. wasm(wasi)은 지원하지 않는다(`os` 파일 함수와 같음).
   ```cy
   use net
   conn := net.connect('whois.iana.org', 43, {timeout=time.seconds(5)})!   -- 이름 풀기 · 주소마다 시도
   conn.write('example.com\r\n')!
   text := conn.read_all()!                     -- 상대가 닫을 때까지, `read(buf)`는 받은 바이트 수
   server := net.listen('127.0.0.1', 0)!        -- 포트 0은 빈 포트, `server.port()`
   client := server.accept()!
   addrs := net.resolve('example.com')!         -- []str, IPv4 · IPv6
   ```
   오류: `ConnectionRefused` · `TimedOut` · `HostNotFound` · `ConnectionReset` 외에는 `os.Error`와 같은 이름.
2. 새 모듈 `http`. 기존 Zig `std.http.Client` 바인딩(TLS 포함)을 감싸 `Response{status, headers, body}`를 돌려준다.
   Go · Nim처럼 4xx · 5xx는 오류가 아니다(연결 실패 · 시간 초과만 오류). `os.fetch_url`은 없앤다(1.0 전, 깨지는 변경).
   ```cy
   use http
   res := http.get('https://example.com', {timeout=time.seconds(10)})!
   print('%{res.status} %{res.body.len()}')
   ```
3. 예제 셋. 데모는 같은 프로그램에서 `spawn`한 스레드의 작은 서버를 상대로 돌아 인터넷 없이 끝난다.
   - `whois.cy`: IANA에 묻고 `refer:`가 가리키는 등록소에 다시 묻는다(TCP 43).
   - `port_scanner.cy`: 시간 제한을 둔 연결을 여러 스레드로 나눠 연 포트를 찾는다.
   - `site_checker.cy`: URL 목록을 정한 간격마다 GET하고 상태 코드와 걸린 시간을 보인다.
   - `ip_country.cy`: 공개 API에 HTTP로 묻고 JSON을 읽는다(사용자가 더함).

## 구현 (`net`, 2026-12-05)

- `src/std/net.cy`(공개 API와 플랫폼 분기), POSIX extern · 상수는 `libc.cy` · `libc.{linux,macos}.cy`, Windows는
  `windows/ws2_32.cy`(바인딩만). `os.Error`에 `ConnectionReset` · `AddressInUse` · `Unreachable` · `HostNotFound`.
- 연결 시간 제한: 비차단 `connect` 뒤 `poll`(Windows `WSAPoll`), 이어 `SO_ERROR`. 기한은 주소 전체에 하나이고, 주소마다 남은 시간을 남은 주소 수로 나눈 몫을 준다(2초보다 짧으면 2초, Go `partialDeadline`).
  읽기 · 쓰기 제한은 `SO_RCVTIMEO` · `SO_SNDTIMEO`(POSIX는 `EAGAIN`을 `TimedOut`으로).
- `write`는 다 보낼 때까지 되풀이한다(Python `sendall`, Go `Write`). 부분 쓰기를 돌려주는 `File.write`와 다르다.
- `SIGPIPE`: Linux는 `send`의 `MSG_NOSIGNAL`, macOS는 `SO_NOSIGPIPE`. 소켓은 자식 프로세스가 물려받지 않는다
  (`FD_CLOEXEC`, Windows `WSA_FLAG_NO_HANDLE_INHERIT`).
- 리스너: POSIX는 `SO_REUSEADDR`(재시작한 서버가 `TIME_WAIT` 중에도 포트를 잡음). Windows는 그 옵션이 남의 포트를 빼앗게 해서
  쓰지 않는다(Go와 같음).
- 스레드로 보내기: `Conn` · `Listener`의 `@send`가 소켓을 복제한다(POSIX `F_DUPFD_CLOEXEC`, Windows `WSADuplicateSocketW`).
  `NoCopy` 인자를 `spawn`에 넘기는 길이 없어 core `@thread_entry`가 `@call(func, args)`로 튜플을 값으로 넘기게 고쳤다.
- 리뷰(Fable) 반영: 큰 시간 제한이 `poll`의 `c_int` ms를 넘쳐 panic하던 것(나눠 기다림), 첫 주소가 시간을 다 쓰던 것(위
  몫), `EADDRNOTAVAIL`이 `AddressInUse`이던 것(`Unreachable`로), 빈 이름이 macOS에선 이 컴퓨터 · Linux에선 없음이던 것
  (`InvalidArgument`), Windows `WSANO_RECOVERY` · `WSAENETDOWN` 매핑. 남은 것: Windows 10 2004 이전의 `WSAPoll`은 연결 실패를
  알리지 않아 시간 제한 없는 연결이 멈출 수 있다. `set_timeout`은 `send`마다 새로 걸려 큰 `write`는 더 오래 걸릴 수 있다.- Windows 실측(2026-12-05): `modules/net.cy`와 실제 `whois.iana.org` 조회가 통과. `set_timeout`의 `DWORD` 변환 컴파일 오류를
  고쳤다(Windows 분기는 그곳에서만 컴파일된다).
