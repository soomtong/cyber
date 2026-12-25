# `net` · `http`: 네트워크 모듈 (2026-12-04)

상태: 결정(2026-12-05, 모두 권장안). `net`은 Cyber에서 libc · `ws2_32`를 부르고, `http` 모듈을 더하고, `os.fetch_url`은
없앤다. 예제는 whois, 포트 스캐너, 사이트 점검기, IP로 나라 찾기다(넷 모두). 범주는 사용자 결정(2026-12-04): karan
Networking.

## 계기

karan Networking 과제(FTP, 대역폭 감시, 포트 스캐너, 메일 확인, IP로 나라 찾기, whois, 시간 맞춰 사이트 점검) 가운데
std만으로 쓸 수 있는 것이 없다.

- 소켓이 없다. TCP로 연결해 쓰고 읽을 길이 없다(whois, 포트 스캐너).
- HTTP는 `os.fetch_url(url) -> str` 하나뿐이다. 상태 코드와 헤더가 없고, 시간 제한도 없고, 실패가 오류 값이 아니라 Zig
  오류다. 사이트 점검기는 상태 코드와 걸린 시간을 봐야 한다.
- 예제의 데모(인자 없이 돌리는 모드)와 테스트는 인터넷 없이 돌아야 한다. 그러려면 같은 프로그램 안에 작은 서버(`listen`
  · `accept`)를 띄울 수 있어야 한다.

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

1. 새 모듈 `net`(TCP 클라이언트와 서버). 구현은 `os`처럼 Cyber에서 libc(POSIX)와 `ws2_32`(Windows)를 부른다. 연결과
   서버는 `NoCopy`이고 소멸자가 닫는다. wasm(wasi)은 지원하지 않는다(`os` 파일 함수와 같음).
   ```cy
   use net
   conn := net.connect('whois.iana.org', 43, {timeout: time.seconds(5)})!   -- 이름 풀기 · 주소마다 시도
   conn.write('example.com\r\n')!
   text := conn.read_all()!                     -- 상대가 닫을 때까지, `read(buf)`는 받은 바이트 수
   server := net.listen('127.0.0.1', 0)!        -- 포트 0은 빈 포트, `server.port()`
   client := server.accept()!
   addrs := net.resolve('example.com')!         -- []str, IPv4 · IPv6
   ```
   오류는 `ConnectionRefused` · `TimedOut` · `HostNotFound` · `ConnectionReset` 외에는 `os.Error`와 같은 이름을 쓴다.
2. 새 모듈 `http`. 기존 Zig `std.http.Client` 바인딩(TLS 포함)을 감싸 `Response{status, headers, body}`를 돌려준다. Go ·
   Nim처럼 4xx · 5xx는 오류가 아니다(연결 실패 · 시간 초과만 오류). `os.fetch_url`은 없앤다(1.0 전, 깨지는 변경).
   ```cy
   use http
   res := http.get('https://example.com', {timeout: time.seconds(10)})!
   print('%{res.status} %{res.body.len()}')
   ```
3. 예제 셋. 데모는 같은 프로그램에서 `spawn`한 스레드의 작은 서버를 상대로 돌아 인터넷 없이 끝난다.
   - `whois.cy`: IANA에 묻고 `refer:`가 가리키는 등록소에 다시 묻는다(TCP 43).
   - `port_scanner.cy`: 시간 제한을 둔 연결을 여러 스레드로 나눠 연 포트를 찾는다.
   - `site_checker.cy`: URL 목록을 정한 간격마다 GET하고 상태 코드와 걸린 시간을 보인다.
   - `ip_country.cy`: 공개 API에 HTTP로 묻고 JSON을 읽는다(사용자가 더함).

## 구현 (`net`, 2026-12-05)

- 공개 API와 플랫폼 분기는 `src/std/net.cy`에 있다. POSIX extern과 상수는 `libc.cy` · `libc.{linux,macos}.cy`에, Windows
  바인딩은 `windows/ws2_32.cy`에 있다. `os.Error`에 `ConnectionReset` · `AddressInUse` · `Unreachable` ·
  `HostNotFound`를 더했다.
- 연결 시간 제한은 비차단 `connect` 뒤에 `poll`(Windows `WSAPoll`)로 기다리고 이어 `SO_ERROR`를 본다. 기한은 주소 전체에
  하나다. 주소마다 남은 시간을 남은 주소 수로 나눈 몫을 준다(2초보다 짧으면 2초, Go `partialDeadline`).
- 읽기 · 쓰기 제한은 `SO_RCVTIMEO` · `SO_SNDTIMEO`를 쓴다(POSIX는 `EAGAIN`을 `TimedOut`으로 바꾼다).
- `write`는 다 보낼 때까지 되풀이한다(Python `sendall`, Go `Write`). 부분 쓰기를 돌려주는 `File.write`와 다르다.
- `SIGPIPE`를 막으려고 Linux는 `send`에 `MSG_NOSIGNAL`을, macOS는 `SO_NOSIGPIPE`를 쓴다. 소켓은 자식 프로세스가 물려받지
  않는다(`FD_CLOEXEC`, Windows `WSA_FLAG_NO_HANDLE_INHERIT`).
- 리스너는 POSIX에서 `SO_REUSEADDR`을 건다. 재시작한 서버가 `TIME_WAIT` 중에도 포트를 잡는다. Windows에서는 그 옵션이
  남의 포트를 빼앗게 해서 쓰지 않는다(Go와 같음).
- 스레드로 보낼 때는 `Conn` · `Listener`의 `@send`가 소켓을 복제한다(POSIX `F_DUPFD_CLOEXEC`, Windows
  `WSADuplicateSocketW`). `NoCopy` 인자를 `spawn`에 넘기는 길이 없어, core `@thread_entry`가 `@call(func, args)`로
  튜플을 값으로 넘기게 고쳤다.
- 리뷰(Fable)를 반영해 고친 것:
  - 큰 시간 제한이 `poll`의 `c_int` ms를 넘쳐 panic했다. 이제 나눠 기다린다.
  - 첫 주소가 시간을 다 썼다. 이제 위의 몫을 준다.
  - `EADDRNOTAVAIL`이 `AddressInUse`였다. `Unreachable`로 바꿨다.
  - 빈 이름이 macOS에서는 이 컴퓨터, Linux에서는 없음이었다. `InvalidArgument`로 바꿨다.
  - Windows `WSANO_RECOVERY` · `WSAENETDOWN`의 매핑을 고쳤다.
- 남은 것은 둘이다. Windows 10 2004 이전의 `WSAPoll`은 연결 실패를 알리지 않아 시간 제한 없는 연결이 멈출 수 있다.
  `set_timeout`은 `send`마다 새로 걸려 큰 `write`는 더 오래 걸릴 수 있다.
- Windows 실측(2026-12-05): `modules/net.cy`와 실제 `whois.iana.org` 조회가 통과했다. `set_timeout`의 `DWORD` 변환
  컴파일 오류를 고쳤다(Windows 분기는 그곳에서만 컴파일된다).

## 구현 (`http`, 2026-12-05)

- API는 `src/std/http.cy`, 바인딩 `_fetch`는 `src/std/http.zig`에 있다. Zig `std.http.Client`의 낮은 수준 API(`request`
  · `receiveHead` · `readerDecompressing`)로 상태, 이유, 헤더, 본문을 얻는다. `fetch`는 상태만 돌려준다.
- 시간 제한: Zig 클라이언트에는 동작하는 제한이 없다(`ConnectTcpOptions.timeout`은 쓰이지 않음). `stdx.io()`는 동시성이
  없다. 그래서 `http` 전용 `Io.Threaded`(처음 쓸 때 만듦)와 그 위의 클라이언트를 두고, `Io.Select`로 요청과 `sleep`을
  경주시킨다. 진 쪽은 취소된다(막힌 시스템 호출은 신호로 깨움). 실측하니 응답 대기 500 ms 제한이 505 ms에, 연결 대기 300
  ms가 306 ms에 끝난다.
- 잘린 본문: 연결이 닫히면 클라이언트는 본문이 `Content-Length`보다 짧아도 성공으로 끝낸다. 그래서 압축 없는 본문은
  길이를 비교해 `BadResponse`로 돌린다.
- 기존 결함: `StdHttpClient.fetch`가 `response_writer = null`로 본문을 버려 `os.fetch_url`과 URL import가 늘 빈
  본문이었다. `Allocating` writer로 고쳤다.
- 리뷰(Fable)를 반영해 고친 것:
  - 본문을 받는 중의 취소와 잘린 gzip이 `bodyErr().?`에서 프로세스를 죽였다.
  - URL의 공백 · CR LF로 요청 줄에 헤더를 끼울 수 있었다.
  - 빈 헤더 이름이 assert에 걸렸다.
  - 304 · 204 · 1xx의 `Content-Length`를 본문 길이로 보았다.
  - `[::1]`이 `Unknown`이었다. `InvalidUrl`로 바꾸고 문서에 미지원이라고 적었다.
- 클라이언트가 스스로 보내는 헤더(`Host` · `User-Agent` · `Accept-Encoding` · `Content-Type`)는 사용자의 것으로
  대체하고, `Content-Length` · `Transfer-Encoding` · `Connection`은 거부한다.
- 리다이렉트를 직접 따라간다. Zig 0.17 클라이언트는 `privileged_headers`를 받기만 하고 보내지 않는다(결함). 그래서 인증
  헤더를 다른 호스트에 넘기지 않으려면 처음부터 막을 수밖에 없었다.
  - `Authorization` · `Proxy-Authorization` · `Cookie`는 첫 URL과 같은 스킴 · 호스트 · 포트에만 보낸다. 상위 도메인이
    같으면 보내는 Zig보다 더 엄격하다.
  - 303은 GET으로 바꾼다.
  - `Location`은 64 KiB 버퍼에 쌓는다.
- `Threaded.init`이 `SIGPIPE`에 처리기를 달아, `cyber app.cy | head -1`이 `print`의 `BrokenPipe`로 panic(rc 134)했다.
  이제 `print`가 그때 기본 동작으로 되돌려 신호로 끝난다(rc 141, 전과 같음).
- 두 번째 리뷰를 반영해 고친 것:
  - `Location`의 공백 · LF가 다음 요청 줄에 실렸다. 이제 `BadResponse`다.
  - 다른 서버로 간 뒤에도 사용자 `Host`가 남았다.
  - 본문 없는 `POST`가 301 · 302에서 `POST`로 다시 나갔다. 브라우저 · curl · Zig처럼 `GET`으로 바꾼다.
  - zstd가 `Accept-Encoding`에 없어 `BadResponse`였다. 버퍼도 `window_len + block_size_max`가 필요하다.
  - 사용자 `Authorization`과 URL의 `user:pass@`가 둘 다 나갔다.
- 작업자 풀: `spawn` 둘을 잇달아 하면 두 번째가 작업자를 못 얻던 결함을 대기열 수로 고쳤다. 작업자는 CPU가 적어도 최소
  2개로 한다. 소켓을 기다리는 작업이 작업자를 붙잡으므로, 서버 둘을 띄우는 테스트 · 예제가 1 · 2 CPU에서 서로를 기다리지
  않게 하려는 것이다. 스레드를 못 만들어도 `spawn`은 실패하지 않고 쉬는 작업자나 `await`에서 돈다.
- `spawn`에 ASCII가 아닌 문자열을 넘기면 panic('Retaining untracked heap object')했다(HEAD에도 있던 결함).
  `@init_ustr_undef(thread, len)`가 다른 스레드의 버퍼를 `^StrBuffer`로 받아 이 스레드에서 retain했기 때문이다. ASCII
  쪽처럼 `Ptr`로 받는다.

## 예제가 드러낸 빈 곳 (2026-12-05)

`whois.cy` 리뷰(Fable)에서:
- `Listener.set_timeout(d)`를 더했다. 가짜 서버가 연결을 못 받으면 데모가 `accept`에서 영원히 멈췄다. Go
  `SetDeadline`처럼 `accept` 전에 `poll`(Windows `WSAPoll`)로 기다린다. 시간이 0이어도 한 번은 본다. 전에는 남은 시간이
  음수면 `poll` 없이 `TimedOut`이었다. `connect` 시간 제한도 같은 도우미를 쓴다.
- `net.split_host_port` · `join_host_port` · `HostPort`를 더했다. 전에는 referral의 `host:port`를 콜론 위치로 가르는
  우회를 썼다.
  - Go `SplitHostPort`처럼 대괄호 안은 어떤 호스트든 받고, `[]:80`과 `:80`은 빈 호스트이고, 앞의 0은 허용한다(`0080`).
    숫자 아닌 포트와 대괄호 안의 `[`는 거부한다.
  - Go와 다른 점은 빈 포트(`h:`)가 `InvalidArgument`라는 것이다(포트가 `int`라서).
  - 기본 포트를 받는 오버로드는 포트를 빼도 되고 맨 IPv6를 받는다. 대신 그룹 수와 `::`를 검사한다(`a:b:c`,
    `http://h:80`은 거부).
  - `join_host_port`는 포트를 검사하지 않는다.
  - Rust `SocketAddr`는 IP만 받고, Python은 `urllib`의 `hostname` · `port`를 쓴다. Zig std에는 없다.
- 상수를 옵션 자리에 쓰지 못했다(`{timeout: Timeout}`가 'Unsupported expansion of compile-time value'). 이제
  `ct_inline.value`가 옵션을 펼친다. 구조체 상수의 펼침은 owned다(구조체 리터럴과 같게).
  - 남은 것: `f(?T)`와 `f(T)` 오버로드에 상수를 넘기면 모호하다는 오류가 난다(전에는 펼침 오류). 그 문구가 권하는
    `Rec(R)`은 구조체에서 안 된다.
- `trim_right('\r\n')`은 접미 문자열을 자른다(문자 집합 아님). 예제는 인자 없는 `trim_right()`를 쓴다.

`port_scanner.cy`에서: `[]int`와 `str` 필드 레코드를 `spawn`에 주고받지 못했다. `project_spawn_result_ownership.md`
"슬라이스와 레코드 보내기"에 적었다.

`port_scanner.cy` 리뷰(Fable)에서:
- 소켓을 기다리는 스레드가 CPU 몫을 잡아, `-workers=64`가 10코어에서 9개씩만 돌았다(64포트 300 ms 대기 2.1 s, 기대 0.3
  s).
  - 비교: Go는 시스템 콜 중인 goroutine의 P를 떼어 다른 M에 준다(`entersyscall`). Rust tokio에는 `spawn_blocking`
    풀(기본 512)과 `block_in_place`가 있다. Nim · Python은 OS 스레드 그대로다(GIL은 I/O에서 풀린다). Zig std에는
    `Io.Threaded`가 있다.
  - 고른 것은 Go 꼴이다. 작업자가 기다리는 C 호출 앞뒤에 `enterBlocking` · `exitBlocking`을 부르면 그동안 CPU 몫에서
    빠진다. 이때 대기열에 작업이 있고 쉬는 작업자가 없으면 작업자를 하나 더 띄운다(CPU 수보다 최대 256개 더, 스레드는
    미리 만들지 않는다). 기다림이 끝나도 CPU 몫을 넘는 작업자가 그 작업을 마저 돌린다(잠깐 넘칠 수 있다, Go도 같다).
  - 이 표시를 하는 곳은 `net`(`poll` · `recv` · `send` · `accept` · `getaddrinfo`), `http`(`_fetch` 전체),
    `time.sleep`이다.
  - `net`은 builtin 모듈이 아니라 `@` 내장을 못 부른다. 그래서 사용자도 쓸 수 있는 `c.blocking_begin()` ·
    `c.blocking_end()`로 했다. FFI로 기다리는 C 함수를 부르는 사용자 코드도 같은 대접을 받는다.
  - fiber와 소켓을 엮는 것(`scope` 안에서 `read`가 suspend)은 이벤트 루프가 필요해 미뤘다.
- `shares[i % n] += x`가 원소를 읽어 새 slice를 만들고 되써, 덧붙일 때마다 복사했다(1만 번 0.97 s). `op=` 메서드를 찾는
  경로가 이름 · 필드만 받았기 때문이다. 이제 인덱스는 `stabilizeOpAssignLeft`가 그릇과 인덱스를 숨은 지역 변수에 한 번
  담은 뒤 메서드를 찾는다. 인덱스 안의 호출을 한 번만 보는지는 평가 순서 테스트가 잡는다. 메서드가 없는 원소(`int`,
  `str`)는 전처럼 읽고 쓴다.
- 배너를 검증 없이 `str(bytes)`로 터미널에 내, 서버가 ESC · BEL로 터미널을 조작할 수 있었다. 두 함수를 더했다.
  - `str.from_utf8_lossy`: 이름과 뜻은 Rust를 따랐다(Python `decode(errors='replace')`).
  - `str.escape()`: Rust `escape_debug`에 가깝되 따옴표는 두고, C1 제어와 UTF-8이 아닌 바이트도 보인다(Python `repr`의
    몸통).
- 배너를 `read` 한 번으로 읽어 `220-fi`처럼 잘렸다. 이제 `Conn`이 `io.Reader`가 되어 `io.Scanner`로 줄을 읽는다.
  - 줄바꿈 없이 끝없이 보내는 서버를 막으려고 `next_line(limit)`을 두었다. Python `readline(limit)`처럼 잘라 돌려주고
    나머지는 다음 줄이 된다. Go `bufio.Scanner`는 `ErrTooLong` 오류이고, Rust는 `take(n).read_line`을 쓴다.
  - 이때 `io.Scanner`가 `os.File` · `Conn`에 컴파일되지 않던 결함이 드러났다(`error.EndOfFile` 비교가 닫힌
    `os.Error`에서 오류). 끝을 알리는 길은 `read`가 0을 돌려주는 것 하나로 했다.
- `net.resolve('localhost')`가 `::1`을 먼저 주어 스캐너가 IPv6를 훑었다. `resolve(host, {family: .ipv4})`를 더했다(Go
  `LookupIP("ip4", ...)`, Python `getaddrinfo(family=AF_INET)`). 예제는 nmap처럼 기본이 IPv4이고 `-6`을 받는다.
- 남은 것: `connect`가 숫자 주소에도 `getaddrinfo`를 부른다. `os.parse_args`가 모르는 옵션을 `rest`에 넣는다(2026-12-13
  고침: 종료 코드 2, `project_seq_access_args.md`).
- 루프백 고번호 포트에서 드물게 나던 `InvalidArgument`는 원인을 찾아 고쳤다(2026-12-05, 0.5.9). `lc.errno`가
  `#[extern] global`이라, 모듈을 실을 때 한 번 `dlsym`한 주소, 곧 메인 스레드의 `errno`를 모든 스레드가 읽었다.
  glibc에서 작업자의 소켓 호출이 실패하면 메인 스레드의 마지막 코드(`EINVAL`)가 나왔다. 이제 `lc.errno()`가 부르는
  스레드의 것을 읽는다(`__errno_location()` · `__error()`).

`site_checker.cy`에서 (2026-12-07):
- `http.Response`가 최종 URL도, 지나온 리다이렉트도 주지 않아 "어디로 갔는지"를 보일 수 없었다(`redirects=0`으로 직접
  따라가는 것은 우회).
  - 비교: Python `requests`는 `r.url` · `r.history`(응답 목록), reqwest는 `Response::url()`만, Go는
    `resp.Request.URL`(앞 요청은 `Request.Response` 사슬), Node `fetch`는 `res.url` · `res.redirected`를 준다. Zig
    std에는 없다.
  - 고른 것은 `Response.url str`과 `Response.redirects []Redirect`(`status` · `url`)다. 응답 전체를 남기는 `history`는
    본문 · 헤더까지 쥐어 무겁고, 점검 도구가 보는 것은 상태와 URL뿐이다.
  - 두 곳 모두 `user:password@`를 뺀다. 출력 · 로그에 내는 값이기 때문이다. Python · Go는 남긴다.
  - Fable 리뷰를 반영해 셋을 고쳤다. 다음 URL을 담는 `Redirect.location`을 더했다(예제와 문서가 `i + 1` 짝짓기를
    되풀이했다). `Location`의 0x80 이상 바이트는 percent-encode한다(C1 `U+009B`가 CSI로 터미널을 움직였다). reason에
    제어 문자가 있으면 `BadResponse`다.
- `spawn http.get(url)`이 안 됐다. 까닭이 셋이었다.
  - (1) 오버로드된 진입 함수가 메시지 없는 'AmbiguousSymbol'을 냈다. `spawn`은 함수를 값으로 넘기므로 인자를 보기 전에
    하나를 골라야 한다.
    - 인자 수로 고른다. 호출을 분석하는 동안만 callee를, 고른 함수를 가리키는 합성 노드(`Chunk.entry_pick_node`)로
      바꿨다가 되돌린다. 제네릭 본문을 다시 분석할 때 다시 고르게 하려는 것이고, 중첩 `spawn`은 앞 값을 복원한다.
    - `f[i]`를 사용자 문법으로 열지 않았다. 선언 순서에 묶여 조용히 다른 함수를 가리키게 된다(두 번째 Fable 리뷰).
    - 인자 수가 같으면 오류다. 인자 타입으로 고르려면 인자를 두 번 분석해야 하고 move · borrow 기록이 겹친다.
  - (2) `Response`의 `Map`을 보낼 수 없었다. `HashMap.@send`를 더했다. 키와 값을 `@send`로 보내고, 버퍼는 새 내장
    `@alloc_in(thread, n)`으로 받는 스레드의 힙에 만든다. 묘비도 그대로 옮겨 탐색 위치를 유지한다. `@sendable_fields`의
    조건은 `is_copyable`에서 "`NoCopy`를 스스로 선언하지 않음"(`type.implements(T, NoCopy)`)으로 바꿨다.
  - (3) `Future.await`가 결과를 복사해 `NoCopy` 결과를 돌려주지 못했다. 이제 `await`는 `NoCopy` 결과의 바이트를 옮기고
    칸을 비운다(Rust `JoinHandle::join`이 소비하는 것과 같은 뜻, 두 번째는 panic).
- `switch` 식의 분기가 블록을 받지 못한다(`case '/slow': sleep; break value`). 예제는 `if` 하나를 `switch` 앞에 두어 더
  읽기 쉬워졌다. 다시 걸리면 본다. 값을 내는 블록은 여전히 없다. 떠나는 분기는 `ip_country.cy`에서 열었다(아래).

`ip_country.cy`에서 (2026-12-07):
- 데이터로 RDAP(`rdap.org/ip/...`)은 버렸다. ARIN 응답에 `country`가 없고 등록자 vCard 주소 문자열 끝 줄("United
  States")에만 있기 때문이다. 대신 다섯 RIR의 `delegated-*-extended-latest`(합쳐 약 46 MB, 범위마다 국가 코드)를
  `spawn http.get`으로 한꺼번에 받는다. 준 범위(`allocated` · `assigned`)만 남기고 같은 나라 · 같은 RIR의 이웃을 합쳐(약
  33만 → 21만) 캐시한다. 일주일 지나면 다시 받는다.
- IP 주소 타입이 없었다(내부 `is_ipv4`뿐).
  - 비교: Go `netip.Addr`(비교 가능한 값, `Next` · `Prefix(bits)` · `Compare`, zone 지원) · `netip.Prefix`(`Contains` ·
    `Masked`), Python `ipaddress`(`ip + n`, `ip_network`의 `[-1]`), Rust `IpAddr`(u32 · u128 변환), Zig
    `Ip4Address.parse` · `Ip6Address.parse`, Nim `parseIpAddress`.
  - 고른 것은 Go 꼴의 값 타입 `IpAddr`(`hi` · `lo r64` + `v4`, 힙 없음, 부호 없는 비교)와 `Prefix`다. 이름은 Python ·
    Go를 섞어 `parse_ip` · `parse_prefix` · `add(n)` · `first()` · `last()` · `contains`로 했다.
  - zone은 거부한다. 쓰임이 드물고, 넣으면 비교 · 문자열 규칙이 늘어난다. 앞자리 0은 Go · Python처럼 거부한다.
  - `resolve`는 여전히 `[]str`을 준다(바꾸면 깨지는 변경, 다시 걸리면 본다).
- 성능: 처음에 `split` · `int.parse`로 쓴 `parse_ip`는 21만 줄 두 번에 1.2초가 걸렸다(호출당 약 2.7 µs). 바이트를 한 번
  훑는 판은 3.5배 빨라 캐시 적재 전체가 0.73초다(Python `ipaddress` 0.8초). 400건의 무작위 · 경계 사례를 Python과 대조해
  같다.
- `os.cache_dir()`를 더했다(Go `os.UserCacheDir`, Rust `dirs::cache_dir`, Nim `getCacheDir`, Python은 표준에
  없음(`platformdirs`)). `?str`을 돌려준다. `FileInfo`의 `mtime_sec` · `mtime_nsec`를 `time.Time`으로 주는 메서드는
  `os`가 `time`을 실어야 해서(모든 `use os` 시작 비용) 넣지 않았다. 예제는 `time.unix(sec, nsec)`를 쓴다.
- `switch` 식 분기에 `=> continue`를 쓸 수 있게 했다. 전에는 `?else continue`는 되는데 분기는 'Expected
  expression.'이었다. Rust는 `_ => continue`, Zig는 `else => continue`를 쓴다. 파서는 `=>` 뒤의 `return` · `break` ·
  `continue`를 한 문장 블록으로 읽는다. sema는 끝에 닿지 않는 블록 분기를 허용하고, 그동안 결과를 담는 지역 변수를 정리
  대상에서 뺀다. 빼지 않으면 `continue`가 채워지지 않은 결과를 해제해 double free가 난다.
- 남은 것: 상수 표를 `const`에서 `net.parse_prefix(...)`로 읽지 못한다. 컴파일 타임 평가기(`cte.zig`)가 식 안의
  `?else return ...` 블록을 지원하지 않는다(식 평가가 `return`을 전파할 길이 없음). 예제는 `.unwrap()`을 쓴다(Go
  `MustParsePrefix` 관용구).
- `if net.parse_ip(q) |ip|:`도 걸렸다(`project_result_if_unwrap.md`의 두 번째 사례, `!else` 블록으로 씀).
