# net: Unix 도메인 소켓과 UDP

2026-12-07. API 빈틈 검토 2순위의 "`net` Unix 소켓(필요) · UDP(보통)"이다. `net`에는 TCP `connect`와 `listen`만 있었다.
Unix 소켓은 로컬 데몬(Docker `/var/run/docker.sock`, systemd, 데이터베이스)과 말하는 스크립트에 쓴다. UDP는 DNS, syslog,
statsd, 장치 탐색처럼 한 번 보내고 받는 일에 쓴다.

## 비교

| | Unix 소켓 | UDP |
| --- | --- | --- |
| Python | `socket(AF_UNIX)` + `connect(path)` · `bind(path)`(파일을 지우지 않음) | `socket(AF_INET, SOCK_DGRAM)`, `sendto` · `recvfrom` |
| Go | `net.Dial("unix", p)`, `net.Listen("unix", p)`(`Close`가 파일을 지움) | `net.ListenPacket("udp", a)`, `ReadFrom` · `WriteTo`, `DialUDP` |
| Rust std | `UnixStream::connect`, `UnixListener::bind`(지우지 않음) | `UdpSocket::bind`, `send_to` · `recv_from`, `connect` 뒤 `send` · `recv` |
| Nim | `connectUnix` · `bindUnix` | `newSocket(sockType=SOCK_DGRAM)`, `sendTo` · `recvFrom` |
| Node | `net.connect({path})`, `server.listen(path)`(있으면 `EADDRINUSE`) | `dgram.createSocket('udp4')`, `bind` · `send` · `'message'` 이벤트 |
| Zig std | `net.Address.initUnix` | `posix.sendto` · `recvfrom` |

## 결정

- `net.connect_unix(path) -> os.Error!Conn`과 `net.listen_unix(path) -> os.Error!Listener`를 둔다. TCP와 같은 `Conn` ·
  `Listener`라 `io.Scanner`, `set_timeout`, `accept`, `spawn` 보내기가 그대로 된다.
  - 경로가 이미 있으면 `error.AddressInUse`다(Node · Rust와 같다). 남은 파일을 몰래 지우지 않는다.
  - 닫아도 파일은 남는다(Python · Rust). 처음에는 Go처럼 닫을 때 지우려 했다. 그런데 `spawn`이 `Listener`를 옮기면 보낸
    쪽 원본이 `@send` 뒤 닫히며 파일을 지워, 서버 스레드가 듣는 동안 새 클라이언트가 들어오지 못했다. `@send`는
    `&Listener`를 받으므로 원본에서 지울 책임을 뺄 수 없다. 그래서 스크립트가 끝에 `os.remove_file(path)`를 부른다.
  - 경로가 플랫폼의 `sun_path`(macOS 103바이트, Linux · Windows 107바이트)를 넘으면 `error.NameTooLong`이다. Linux의
    추상 이름공간(`@name`)은 열지 않는다.
  - Windows 10 1803부터의 `AF_UNIX`도 같은 함수로 된다.
- `net.udp_bind(host, port) -> os.Error!UdpSocket`을 둔다(Rust `UdpSocket::bind`). 보내기만 하는 쪽은
  `udp_bind('0.0.0.0', 0)`을 쓴다.
  - `sock.send_to(data, host, port)`는 데이터그램 하나를 보낸다. 이름은 소켓의 주소 체계(IPv4 · IPv6)에 맞는 첫 주소로
    푼다.
  - `sock.recv_from(buf) -> os.Error!Datagram`은 데이터그램 하나를 받는다. 돌려주는 값의 필드는 `size` · `host` ·
    `port`다. `len`은 `.len()` 메서드와 헷갈려 피했다. `buf`보다 긴 것은 잘린다(POSIX). 65535바이트면 어떤 UDP도 담긴다.
  - `set_timeout`, `port()`, `close`, `@send`는 `Conn`과 같다.
  - `connect`한 UDP(`send` · `recv`)와 브로드캐스트 · 멀티캐스트 옵션은 미룬다.

## Windows 시험 (2026-12-07)

- 사용자 PC(Windows 10.0.26200)에서 `net_unix_udp.cy` · `net.cy` · `http.cy` · `os_signal.cy` · `await_timeout.cy`가
  통과했다. 고친 것은 `unreleased.md`의 "Windows에서 고친 `net`"에 있다.
- 미해결: Windows `AF_UNIX`에서 클라이언트의 `read_all`이 EOF를 못 받고 멈출 때가 있다(40번 중 4~16번). main이 만든
  리스너를 `spawn`으로 넘기고, 서버 스레드가 받은 연결을 함수 끝의 `@deinit`으로 닫을 때다. 이때 서버 스레드는 끝나
  있다.
  - TCP는 같은 꼴로 0/40이다.
  - 서버가 `conn.close()`를 명시하거나, 닫기 전에 잠깐 쉬거나, 리스너를 서버 스레드 안에서 만들면 0/40이다.
  - `shutdown(SD_SEND)`를 더하거나 `@send`의 `WSADuplicateSocket`을 핸들 넘기기로 바꿔도 남았다.
  - 재현은 `/private/tmp/claude-501/s/311177575853/scratchpad/w2.cy`다(`net_unix_udp.cy`의 앞 24줄).
- 풀림(2026-12-07): `net`의 대기를 `WSAPoll`로 끊은 뒤 같은 재현이 0/60이다(HEAD 11/60). `project_net_stop_waits.md`에
  적었다.

## 멀티캐스트와 목적지 (2026-12-29, 네트워크 계획 3단계)

- 가입은 `MCAST_JOIN_GROUP` · `MCAST_LEAVE_GROUP`(`group_req`)으로 한다. 세 플랫폼과 IPv4 · IPv6이 같은 꼴이고 인터페이스를 번호로 받는다.
  `IP_ADD_MEMBERSHIP`은 플랫폼마다 구조체가 다르다. macOS의 `group_req`는 4바이트로 묶여 주소가 4번째 바이트에서 시작한다.
  macOS는 이 호출에서 인터페이스를 고르지 않아(번호 0은 `EADDRNOTAVAIL`), 인터페이스가 없으면 `IP_ADD_MEMBERSHIP` · `IPV6_JOIN_GROUP`을 쓴다.
- Windows의 오류를 맞췄다(실제 PC에서 확인, 2026-12-29). 이미 든 그룹의 `WSAEINVAL`은 `AddressInUse`로 바꾸고, 없는 인터페이스는
  `iphlpapi.dll`의 `if_indextoname`으로 먼저 봐 `NotFound`로 준다. 기다리는 중에 닫힌 소켓의 `WSAENOTSOCK`은 `InvalidArgument`다.
- 인터페이스는 이름이나 번호(글자)로 받는다. Python은 IPv4에서 인터페이스의 주소를 받지만, 주소 없는 인터페이스를 가리킬 수 없고 IPv6과
  달라 따르지 않았다. Windows는 zone과 같이 번호만 받는다.
- `recv_from`은 `recvmsg`(Windows는 `WSARecvMsg`)로 읽는다. 잘렸는지와 목적지(`IP_PKTINFO` · `IPV6_PKTINFO`)를 함께 안다. CoAP 서버가
  멀티캐스트 요청에 RST를 보내지 않으려면 목적지를 알아야 한다(RFC 7252 8.1). 목적지 주소 자체는 아직 주지 않는다.
- `reuse_port`는 Linux에서 `SO_REUSEADDR`만 켠다(Go와 같다). `SO_REUSEPORT`는 이 컴퓨터로 온 데이터그램을 소켓에 나누어 준다. macOS는 둘 다
  필요하다.
- Linux는 `IP_MULTICAST_ALL` · `IPV6_MULTICAST_ALL`을 끈다. 켜진 채(기본)면 같은 컴퓨터의 다른 소켓이 가입한 그룹의 데이터그램도 받는다.
- Apple silicon에서 도는 amd64 컨테이너는 `MCAST_JOIN_GROUP`을 지원하지 않는다('Protocol not available'). 시험은 arm64 컨테이너나
  실제 Linux에서 한다.
- 보내는 설정은 `set_multicast` 하나로 셋을 함께 정한다. 유니캐스트 TTL은 쓸 곳이 없어 두지 않았다.
- 상수와 구조체 배치는 각 플랫폼의 C 헤더로 컴파일해 확인했다.
