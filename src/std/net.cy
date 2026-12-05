use meta
use c
use io
use os
use time

#[cond=meta.system() != .windows]
use lc 'libc'

#[cond=meta.system() == .windows]
use ws 'windows/ws2_32.cy'

#[cond=meta.system() == .windows]
use kernel32 'windows/kernel32.cy'

#[cond=meta.system() == .windows]
use win32 'windows/windows.cy'

--| TCP connections: `connect` to a server, `listen` for clients, and `resolve` a host name.
--|
--| ```cy
--| use net
--|
--| conn := net.connect('whois.iana.org', 43, {timeout=time.seconds(5)})!
--| conn.write('example.com\r\n')!
--| print(str(conn.read_all()!)!)
--| ```
--|
--| The errors are those of `os.Error`: `HostNotFound` when the name has no address, `ConnectionRefused` when nothing
--| listens on the port, `TimedOut` when a time limit runs out, `ConnectionReset` when the other side broke the
--| connection, `Unreachable` when there is no route, and `AddressInUse` for a port that is taken.
--| WebAssembly has no sockets: the functions are `error.Unsupported` there.

-- A socket: a file descriptor on POSIX, a `SOCKET` on Windows. -1 when closed.
-type Socket = int

-type DWORD = switch meta.system():
    case .windows => win32.DWORD
    else => r32

--| How `connect` connects.
type ConnectOptions:
    --| The longest time to wait for the connection, for all the addresses of the host together. `none` waits as
    --| long as the OS does, often more than a minute.
    timeout ?time.Duration = none

--| A TCP connection. It is closed by `close` or when it goes out of scope. It is an `io.Reader`, so an
--| `io.Scanner` reads it a line at a time.
type Conn:
    with io.Reader
    with NoCopy
    -sock Socket

--| A socket that `accept`s connections. It is closed by `close` or when it goes out of scope.
type Listener:
    with NoCopy
    -sock    Socket
    -timeout ?time.Duration = none

--| Connects to `port` of `host`: a name, or an IPv4 or IPv6 address. A name with several addresses is tried address
--| by address until one connects, and the error of the last is returned.
fn connect(host str, port int) -> os.Error!Conn:
    return connect(host, port, {})

fn connect(host str, port int, opts ConnectOptions) -> os.Error!Conn:
    check_port(port)!
    var deadline ?time.Duration = none
    if opts.timeout |t|:
        deadline = time.monotonic() + t
    addrs := lookup(host, port, false)!
    var last os.Error = error.HostNotFound
    for 0..addrs.len() |i|:
        var left ?time.Duration = none
        if deadline |d|:
            rest := d - time.monotonic()
            if rest.is_negative() or rest.to_float() == 0:
                return error.TimedOut
            left = share(rest, addrs.len() - i)
        sock := connect_addr(&addrs[i], left) !else |err|:
            last = err
            continue
        return Conn{sock=sock}
    return last

--| The IPv4 and IPv6 addresses of `host`, as text: `'93.184.215.14'`, `'2606:2800:21f:cb07:6820:80da:af6b:8b2c'`.
--| An address is returned as it is.
fn resolve(host str) -> os.Error![]str:
    return resolve(host, {})

--| The addresses of `host` as `resolve(host)` gives them, only those of `opts.family` when it is given. A host
--| without an address of that version is `error.HostNotFound`. The system often puts IPv6 first, which a scan
--| or a probe of one address may not want: `resolve(host, {family=.ipv4})`.
fn resolve(host str, opts ResolveOptions) -> os.Error![]str:
    var res []str = {}
    for lookup(host, 0, false)! |&a|:
        text := a.text()
        if opts.family |f|:
            if is_ipv4(text) != (f == .ipv4):
                continue
        if !res.contains(text):
            res += text
    if res.len() == 0:
        return error.HostNotFound
    return res

--| The version of an IP address.
type Family enum:
    case ipv4
    case ipv6

type ResolveOptions:
    --| Only the addresses of this version. `none` gives both.
    family ?Family = none

--| Listens for connections on `port` of `host`: `'127.0.0.1'` for this computer alone, `'0.0.0.0'` or `'::'` for
--| every network. Port 0 picks a free port, which `port()` tells.
fn listen(host str, port int) -> os.Error!Listener:
    check_port(port)!
    addrs := lookup(host, port, true)!
    var last os.Error = error.HostNotFound
    for addrs |&a|:
        sock := listen_addr(a) !else |err|:
            last = err
            continue
        return Listener{sock=sock}
    return last

--| A host and a port: `example.com:43`, `[::1]:8080`.
type HostPort:
    with Display
    host str
    port int

--| `host:port`, with the host in brackets when it is an IPv6 address (`[::1]:8080`), as `join_host_port`.
fn (&HostPort) text() -> str:
    return join_host_port(self.host, self.port)

--| Joins a host and a port into `host:port`, with an IPv6 address in brackets: `[::1]:8080`.
fn join_host_port(host str, port int) -> str:
    if host.contains(':'):
        return '[%{host}]:%{port}'
    return '%{host}:%{port}'

--| Splits `host:port` or `[ipv6]:port`, as Go's `SplitHostPort`: the host in brackets may be any host (`[::1]:80`,
--| `[example.com]:22`) and may be empty (`:80`, `[]:80`). A missing port, a port that is not digits from 0 to 65535,
--| a bare IPv6 address (`::1:80`, more than one colon) and stray brackets are `error.InvalidArgument`.
fn split_host_port(s str) -> os.Error!HostPort:
    return split_host_port_or(s, none)

--| As `split_host_port`, but the port may be left out and is then `default_port`: `example.com`, `[::1]`, and a bare
--| IPv6 address (`2001:db8::1`, `fe80::1%eth0`: hex digits, colons, dots and a zone) are on that port. An empty text
--| is `error.InvalidArgument`.
fn split_host_port(s str, default_port int) -> os.Error!HostPort:
    check_port(default_port)!
    if s.len() == 0:
        return error.InvalidArgument
    return split_host_port_or(s, default_port)

-fn split_host_port_or(s str, default_port ?int) -> os.Error!HostPort:
    var host str = s
    var rest str = ''
    if s.starts_with('['):
        close := s.index(']') ?else return error.InvalidArgument
        host = s[1..close]
        rest = s[close + 1..]
        if host.contains('[') or rest.contains('[') or rest.contains(']'):
            return error.InvalidArgument
        if rest.len() > 0 and !rest.starts_with(':'):
            return error.InvalidArgument
    else:
        if s.contains('[') or s.contains(']'):
            return error.InvalidArgument
        if s.last_index(':') |i|:
            host = s[0..i]
            rest = s[i..]
            if host.contains(':'):
                -- `::1:80` is not one address and one port: an IPv6 address with a port is in brackets.
                if default_port == none or !is_bare_ipv6(s):
                    return error.InvalidArgument
                host = s
                rest = ''
    if rest.len() == 0:
        return HostPort{host=host, port=default_port ?else return error.InvalidArgument}
    digits := rest[1..]
    if digits.len() == 0:
        return error.InvalidArgument
    for 0..digits.len() |i|:
        if digits[i] < '0' or digits[i] > '9':
            return error.InvalidArgument
    -- Leading zeros as in Go (`0080`); more digits than a port has are out of range.
    significant := digits.trim_left('0')
    if significant.len() > 5:
        return error.InvalidArgument
    port := if (significant.len() == 0) 0 else int.parse(significant) !else return error.InvalidArgument
    check_port(port)!
    return HostPort{host=host, port=port}

-- Whether `s` is an IPv6 address without brackets: 8 groups of 1 to 4 hex digits, or fewer with one `::`, the last
-- two of which may be an IPv4 address (`::ffff:1.2.3.4`), and a zone after `%` (`fe80::1%eth0`).
-fn is_bare_ipv6(s str) -> bool:
    end := s.index('%') ?else s.len()
    if end == s.len() - 1:
        return false
    for end..s.len() |i|:
        if s[i] <= ' ' or s[i] == '/':
            return false
    addr := s[0..end]
    gaps := addr.split('::')
    if gaps.len() > 2:
        return false
    groups := 0
    for gaps |gap|:
        if gap.len() == 0:
            continue
        parts := gap.split(':')
        for 0..parts.len() |i|:
            part := parts[i]
            if i == parts.len() - 1 and part.contains('.') and gaps[gaps.len() - 1] == gap:
                if !is_ipv4(part):
                    return false
                groups += 2
                continue
            if part.len() == 0 or part.len() > 4:
                return false
            for 0..part.len() |j|:
                b := part[j]
                if !((b >= '0' and b <= '9') or (b >= 'a' and b <= 'f') or (b >= 'A' and b <= 'F')):
                    return false
            groups += 1
    return if (gaps.len() == 2) groups < 8 else groups == 8

-fn is_ipv4(s str) -> bool:
    parts := s.split('.')
    if parts.len() != 4:
        return false
    for parts |part|:
        if part.len() == 0 or part.len() > 3:
            return false
        for 0..part.len() |i|:
            if part[i] < '0' or part[i] > '9':
                return false
        if (int.parse(part) !else 256) > 255:
            return false
    return true

-fn check_port(port int) -> os.Error!void:
    if port < 0 or port > 65535:
        return error.InvalidArgument

-- The time of one of `n` addresses that are left, out of `rest`, as Go gives it: an even share, but at least
-- 2 seconds when there is that much, so that an address that does not answer (IPv6 without a route) leaves time
-- for the next ones and a slow one still has a chance.
-fn share(rest time.Duration, n int) -> time.Duration:
    if n <= 1 or rest.secs() > 1000000000:
        return rest
    part := time.nanos((rest.secs() * 1000000000 + rest.subsec_nanos()) / n)
    min := if (rest < time.seconds(2)) rest else time.seconds(2)
    return if (part < min) min else part

-- Connection.

--| Reads into `buf` and returns the number of bytes read: 0 when the other side has closed the connection, and
--| otherwise as many as have arrived, which can be fewer than `buf` holds. `error.TimedOut` after `set_timeout`.
fn (&Conn) read(buf [&]byte) -> os.Error!int:
    if self.sock == -1:
        return error.InvalidArgument
    if buf.length == 0:
        return 0
    return sock_recv(self.sock, buf)

--| Reads until the other side closes the connection.
fn (&Conn) read_all() -> os.Error![]byte:
    var res []byte = {}
    buf := []byte(16 * 1024, 0)
    while:
        n := self.read(buf.span())!
        if n == 0:
            return res
        res += buf[0..n]

--| Writes all of `data`.
fn (&Conn) write(data str) -> os.Error!void:
    self.write(data.span())!

fn (&Conn) write(buf [&]byte) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    i := 0
    while i < buf.length:
        i += sock_send(self.sock, buf[i..])!

--| The longest time that a `read` or a `write` waits (each `send` of a big `write` anew), or `none` (the start) to wait as long as it takes.
fn (&Conn) set_timeout(timeout ?time.Duration) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    set_sock_timeout(self.sock, timeout)!

--| Closes the connection. Closing it again does nothing.
fn (&Conn) close():
    if self.sock != -1:
        sock_close(self.sock)
        self.sock = -1

fn (&Conn) @deinit():
    self.close()

--| A connection is sent to another thread (`spawn`) as a new handle to the same socket: the thread that sent it
--| closes its own handle as usual, and the connection stays open until the other thread closes its handle.
fn (&Conn) @send(dst Thread) -> Conn:
    return Conn{sock=sock_dup(self.sock)}

-- Listener.

--| The port that the listener listens on, also when `listen` was given 0.
fn (&Listener) port() -> int:
    return sock_port(self.sock)

--| Waits for a client and returns its connection, or `error.TimedOut` after the time of `set_timeout`.
fn (&Listener) accept() -> os.Error!Conn:
    if self.sock == -1:
        return error.InvalidArgument
    if self.timeout |t|:
        #if meta.system() == .windows:
            win_wait(ws.SOCKET(self.sock), ws.POLLRDNORM, t)!
        #else meta.system() == .macos or meta.system() == .linux:
            wait_ready(lc.c_int(self.sock), lc.POLLIN, t)!
    return Conn{sock=sock_accept(self.sock)!}

--| Limits the time that each `accept` waits for a client. `none` (the start) waits as long as it takes.
fn (&Listener) set_timeout(timeout ?time.Duration) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    if timeout |t|:
        if t.is_negative():
            return error.InvalidArgument
    self.timeout = timeout

--| Closes the listener. Closing it again does nothing.
fn (&Listener) close():
    if self.sock != -1:
        sock_close(self.sock)
        self.sock = -1

fn (&Listener) @deinit():
    self.close()

--| A listener is sent to another thread (`spawn`) as a new handle to the same socket, as a `Conn` is.
fn (&Listener) @send(dst Thread) -> Listener:
    return Listener{sock=sock_dup(self.sock), timeout=self.timeout}

-- An address from `getaddrinfo`, copied out of its list.
-type Addr:
    family int
    bytes  []byte

-- The address as text, by `inet_ntop`.
fn (&Addr) text() -> str:
    buf := [64]byte(0)
    -- The address is at 4 in a `sockaddr_in` and at 8 in a `sockaddr_in6`, on every platform.
    at := if (self.family == int(AF_INET)) 4 else 8
    #if meta.system() == .windows:
        _ = ws.inet_ntop(i32(self.family), as *self.bytes[at], *buf[0], 64)
    #else:
        _ = lc.inet_ntop(lc.c_int(self.family), as *self.bytes[at], *buf[0], 64)
    return c.from_strz(*buf[0])

-- `AF_INET` on every platform.
const AF_INET = 2

-- The addresses of `host` for a stream socket on `port`. `passive` for `bind`.
-fn lookup(host str, port int, passive bool) -> os.Error![]Addr:
    -- An empty name is this computer on macOS and nothing on Linux; a NUL would cut the name short.
    if host.len() == 0 or host.contains('\x00'):
        return error.InvalidArgument
    #if meta.system() == .windows:
        -- Winsock counts its users: each start adds one, and no `WSACleanup` takes it away while the program runs.
        data := [ws.WSADATA_SIZE]byte(0)
        rc := ws.WSAStartup(0x0202, as *data[0])
        if rc != 0:
            return os.from_win32_error(int(rc))
        chost := str.initz(host)
        cport := str.initz(str(port))
        hints := ws.ADDRINFOA{flags=if (passive) ws.AI_PASSIVE else 0, family=ws.AF_UNSPEC, socktype=ws.SOCK_STREAM,
            protocol=0, addrlen=0, canonname=none, addr=none, next=none}
        var list Ptr[ws.ADDRINFOA] = none
        c.blocking_begin()
        rc = ws.getaddrinfo(chost.ptr, cport.ptr, &hints, &list)
        c.blocking_end()
        if rc != 0:
            return os.from_win32_error(int(rc))
        var res []Addr = {}
        var cur Ptr[ws.ADDRINFOA] = list
        while cur != none:
            info := cur.*
            bytes := []byte(int(info.addrlen), 0)
            for 0..bytes.len() |i|:
                bytes[i] = (as[Ptr[byte]] info.addr)[i]
            res += Addr{family=int(info.family), bytes=bytes}
            cur = info.next
        ws.freeaddrinfo(list)
        return res
    #else meta.system() == .macos or meta.system() == .linux:
        chost := str.initz(host)
        cport := str.initz(str(port))
        hints := lc.addrinfo{flags=if (passive) lc.AI_PASSIVE else 0, family=lc.AF_UNSPEC, socktype=lc.SOCK_STREAM,
            protocol=0, addrlen=0, canonname=none, addr=none, next=none}
        var list Ptr[lc.addrinfo] = none
        c.blocking_begin()
        rc := lc.getaddrinfo(chost.ptr, cport.ptr, &hints, &list)
        c.blocking_end()
        if rc != 0:
            return gai_error(rc)
        var res []Addr = {}
        var cur Ptr[lc.addrinfo] = list
        while cur != none:
            info := cur.*
            bytes := []byte(int(info.addrlen), 0)
            for 0..bytes.len() |i|:
                bytes[i] = (as[Ptr[byte]] info.addr)[i]
            res += Addr{family=int(info.family), bytes=bytes}
            cur = info.next
        lc.freeaddrinfo(list)
        return res
    #else:
        return error.Unsupported

-- The error of `getaddrinfo`, which has codes of its own.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn gai_error(rc lc.c_int) -> os.Error:
    #if meta.system() == .macos:
        if rc == lc.macos.EAI_NONAME or rc == lc.macos.EAI_NODATA or rc == lc.macos.EAI_AGAIN:
            return error.HostNotFound
    #else:
        if rc == lc.linux.EAI_NONAME or rc == lc.linux.EAI_NODATA or rc == lc.linux.EAI_AGAIN:
            return error.HostNotFound
    return error.Unknown

-fn connect_addr(a &Addr, timeout ?time.Duration) -> os.Error!Socket:
    #if meta.system() == .windows:
        s := win_socket(a.family)!
        var on r32 = 1
        _ = ws.ioctlsocket(s, ws.FIONBIO, &on)
        if ws.connect(s, as *a.bytes[0], i32(a.bytes.len())) != 0:
            code := ws.WSAGetLastError()
            if DWORD(code) != win32.WSAEWOULDBLOCK:
                _ = ws.closesocket(s)
                return os.from_win32_error(int(code))
            win_wait(s, ws.POLLWRNORM, timeout) !else |err|:
                _ = ws.closesocket(s)
                return err
            var so_err i32 = 0
            var len i32 = 4
            _ = ws.getsockopt(s, ws.SOL_SOCKET, ws.SO_ERROR, as *so_err, &len)
            if so_err != 0:
                _ = ws.closesocket(s)
                return os.from_win32_error(int(so_err))
        on = 0
        _ = ws.ioctlsocket(s, ws.FIONBIO, &on)
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(a.family)!
        flags := lc.fcntl(fd, lc.F_GETFL, lc.c_int(0))
        _ = lc.fcntl(fd, lc.F_SETFL, flags || as[lc.c_int] lc.O_NONBLOCK)
        if lc.connect(fd, as *a.bytes[0], lc.socklen_t(a.bytes.len())) != 0:
            #if meta.system() == .macos:
                in_progress := lc.errno() == lc.macos.EINPROGRESS
            #else:
                in_progress := lc.errno() == lc.linux.EINPROGRESS
            if !in_progress:
                err := os.last_error()
                _ = lc.close(fd)
                return err
            wait_ready(fd, lc.POLLOUT, timeout) !else |err|:
                _ = lc.close(fd)
                return err
            var so_err lc.c_int = 0
            var len lc.socklen_t = 4
            #if meta.system() == .macos:
                _ = lc.getsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_ERROR, as *so_err, &len)
            #else:
                _ = lc.getsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_ERROR, as *so_err, &len)
            if so_err != 0:
                _ = lc.close(fd)
                return os.from_errno(int(so_err))
        _ = lc.fcntl(fd, lc.F_SETFL, flags)
        return int(fd)
    #else:
        return error.Unsupported

-- A stream socket that a program it starts does not inherit, and that does not raise `SIGPIPE`.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn new_socket(family int) -> os.Error!lc.c_int:
    fd := lc.socket(lc.c_int(family), lc.SOCK_STREAM, 0)
    if fd == -1:
        return os.last_error()
    _ = lc.fcntl(fd, lc.F_SETFD, lc.FD_CLOEXEC)
    #if meta.system() == .macos:
        var on lc.c_int = 1
        _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_NOSIGPIPE, as *on, 4)
    return fd

-- Waits until `fd` is ready for `events`, or `error.TimedOut`.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn wait_ready(fd lc.c_int, events i16, timeout ?time.Duration) -> os.Error!void:
    var end ?time.Duration = none
    if timeout |t|:
        end = time.monotonic() + t
    while:
        var ms lc.c_int = -1
        if end |e|:
            -- A limit that is up still looks once, so a time of 0 takes what is already there.
            left := e - time.monotonic()
            -- Rounded up, and at most what a `c_int` holds: the loop waits again for the rest.
            ms = lc.c_int(int(if (left.is_negative()) 0 else if (left.secs() >= 2000000) 0x7fffffff else left.millis() + 1))
        p := lc.pollfd{fd=fd, events=events, revents=0}
        c.blocking_begin()
        n := lc.poll(&p, 1, ms)
        c.blocking_end()
        if n > 0:
            return
        if n == 0:
            if end |e|:
                if time.monotonic() >= e:
                    return error.TimedOut
            continue
        if lc.errno() != lc.EINTR:
            return os.last_error()

-fn listen_addr(a &Addr) -> os.Error!Socket:
    #if meta.system() == .windows:
        -- Without `SO_REUSEADDR`, which on Windows lets a second socket bind the port that this one listens on.
        -- Go does the same.
        s := win_socket(a.family)!
        if ws.bind(s, as *a.bytes[0], i32(a.bytes.len())) != 0 or ws.listen(s, 128) != 0:
            code := ws.WSAGetLastError()
            _ = ws.closesocket(s)
            return os.from_win32_error(int(code))
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(a.family)!
        -- A server that restarts can take its port again at once, while the old connections wait out `TIME_WAIT`.
        var on lc.c_int = 1
        #if meta.system() == .macos:
            _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_REUSEADDR, as *on, 4)
        #else:
            _ = lc.setsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_REUSEADDR, as *on, 4)
        if lc.bind(fd, as *a.bytes[0], lc.socklen_t(a.bytes.len())) != 0 or lc.listen(fd, 128) != 0:
            err := os.last_error()
            _ = lc.close(fd)
            return err
        return int(fd)
    #else:
        return error.Unsupported

-fn sock_accept(sock Socket) -> os.Error!Socket:
    #if meta.system() == .windows:
        c.blocking_begin()
        s := ws.accept(ws.SOCKET(sock), none, none)
        c.blocking_end()
        if s == ws.INVALID_SOCKET:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        _ = kernel32.SetHandleInformation(as s, kernel32.HANDLE_FLAG_INHERIT, 0)
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        while:
            c.blocking_begin()
            fd := lc.accept(lc.c_int(sock), none, none)
            c.blocking_end()
            if fd != -1:
                _ = lc.fcntl(fd, lc.F_SETFD, lc.FD_CLOEXEC)
                #if meta.system() == .macos:
                    var on lc.c_int = 1
                    _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_NOSIGPIPE, as *on, 4)
                return int(fd)
            if lc.errno() != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-fn sock_recv(sock Socket, buf [&]byte) -> os.Error!int:
    #if meta.system() == .windows:
        len := if (buf.length > 0x7fffffff) 0x7fffffff else buf.length
        c.blocking_begin()
        n := ws.recv(ws.SOCKET(sock), as buf.base, i32(len), 0)
        c.blocking_end()
        if n == ws.SOCKET_ERROR:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        return int(n)
    #else meta.system() == .macos or meta.system() == .linux:
        while:
            c.blocking_begin()
            n := lc.recv(lc.c_int(sock), as buf.base, lc.size_t(buf.length), 0)
            c.blocking_end()
            if n >= 0:
                return int(n)
            if lc.errno() != lc.EINTR:
                return timeout_error()
    #else:
        return error.Unsupported

-fn sock_send(sock Socket, buf [&]byte) -> os.Error!int:
    #if meta.system() == .windows:
        len := if (buf.length > 0x7fffffff) 0x7fffffff else buf.length
        c.blocking_begin()
        n := ws.send(ws.SOCKET(sock), as buf.base, i32(len), 0)
        c.blocking_end()
        if n == ws.SOCKET_ERROR:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        return int(n)
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .linux:
            flags := lc.linux.MSG_NOSIGNAL
        #else:
            flags := lc.c_int(0)
        while:
            c.blocking_begin()
            n := lc.send(lc.c_int(sock), as buf.base, lc.size_t(buf.length), flags)
            c.blocking_end()
            if n >= 0:
                return int(n)
            if lc.errno() != lc.EINTR:
                return timeout_error()
    #else:
        return error.Unsupported

-- The error of a `recv` or `send`: `EAGAIN` is the time limit of `set_timeout`.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn timeout_error() -> os.Error:
    err := os.last_error()
    return if (err == error.WouldBlock) error.TimedOut else err

-fn set_sock_timeout(sock Socket, timeout ?time.Duration) -> os.Error!void:
    #if meta.system() == .windows:
        -- Milliseconds as a `DWORD`, where 0 waits as long as it takes.
        var ms DWORD = 0
        if timeout |t|:
            if t.is_negative() or t.to_float() == 0:
                return error.InvalidArgument
            whole := t.millis() + (if (t.subsec_nanos() % 1000000 != 0) 1 else 0)
            ms = DWORD(int(if (whole > 0xffffffff) 0xffffffff else whole))
        if ws.setsockopt(ws.SOCKET(sock), ws.SOL_SOCKET, ws.SO_RCVTIMEO, as *ms, 4) != 0 or
            ws.setsockopt(ws.SOCKET(sock), ws.SOL_SOCKET, ws.SO_SNDTIMEO, as *ms, 4) != 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
    #else meta.system() == .macos or meta.system() == .linux:
        -- A time of 0 waits as long as it takes, so a positive time is at least 1 microsecond.
        var tv lc.timeval = {}
        if timeout |t|:
            if t.is_negative() or t.to_float() == 0:
                return error.InvalidArgument
            tv.sec = t.secs()
            tv.usec = as (t.subsec_nanos() + 999) / 1000
            if tv.usec == 1000000:
                tv.sec += 1
                tv.usec = 0
        #if meta.system() == .macos:
            level, rcv, snd := lc.macos.SOL_SOCKET, lc.macos.SO_RCVTIMEO, lc.macos.SO_SNDTIMEO
        #else:
            level, rcv, snd := lc.linux.SOL_SOCKET, lc.linux.SO_RCVTIMEO, lc.linux.SO_SNDTIMEO
        size := lc.socklen_t(type.size(lc.timeval))
        if lc.setsockopt(lc.c_int(sock), level, rcv, as *tv, size) != 0 or
            lc.setsockopt(lc.c_int(sock), level, snd, as *tv, size) != 0:
            return os.last_error()
    #else:
        return error.Unsupported

-fn sock_port(sock Socket) -> int:
    if sock == -1:
        return 0
    buf := [128]byte(0)
    #if meta.system() == .windows:
        var len i32 = 128
        if ws.getsockname(ws.SOCKET(sock), as *buf[0], &len) != 0:
            return 0
    #else meta.system() == .macos or meta.system() == .linux:
        var len lc.socklen_t = 128
        if lc.getsockname(lc.c_int(sock), as *buf[0], &len) != 0:
            return 0
    -- The port is at 2, big-endian, in a `sockaddr_in` and a `sockaddr_in6` on every platform.
    return (int(buf[2]) << 8) || int(buf[3])

-- A new handle to the socket, or -1.
-fn sock_dup(sock Socket) -> Socket:
    if sock == -1:
        return -1
    #if meta.system() == .windows:
        info := [ws.PROTOCOL_INFO_SIZE]byte(0)
        if ws.WSADuplicateSocketW(ws.SOCKET(sock), kernel32.GetCurrentProcessId(), as *info[0]) != 0:
            return -1
        s := ws.WSASocketW(ws.FROM_PROTOCOL_INFO, ws.FROM_PROTOCOL_INFO, ws.FROM_PROTOCOL_INFO, as *info[0], 0,
            ws.WSA_FLAG_OVERLAPPED || ws.WSA_FLAG_NO_HANDLE_INHERIT)
        if s == ws.INVALID_SOCKET:
            return -1
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .macos:
            fd := lc.fcntl(lc.c_int(sock), lc.macos.F_DUPFD_CLOEXEC, lc.c_int(0))
        #else:
            fd := lc.fcntl(lc.c_int(sock), lc.linux.F_DUPFD_CLOEXEC, lc.c_int(0))
        return int(fd)
    #else:
        return -1

-fn sock_close(sock Socket):
    #if meta.system() == .windows:
        _ = ws.closesocket(ws.SOCKET(sock))
    #else meta.system() == .macos or meta.system() == .linux:
        _ = lc.close(lc.c_int(sock))

-- A stream socket that a program it starts does not inherit.
#[cond=meta.system() == .windows]
-fn win_socket(family int) -> os.Error!ws.SOCKET:
    s := ws.WSASocketW(i32(family), ws.SOCK_STREAM, ws.IPPROTO_TCP, none, 0,
        ws.WSA_FLAG_OVERLAPPED || ws.WSA_FLAG_NO_HANDLE_INHERIT)
    if s == ws.INVALID_SOCKET:
        return os.from_win32_error(int(ws.WSAGetLastError()))
    return s

-- Waits until `s` is ready for `events`, or `error.TimedOut`.
#[cond=meta.system() == .windows]
-fn win_wait(s ws.SOCKET, events i16, timeout ?time.Duration) -> os.Error!void:
    var end ?time.Duration = none
    if timeout |t|:
        end = time.monotonic() + t
    while:
        var ms i32 = -1
        if end |e|:
            -- A limit that is up still looks once, so a time of 0 takes what is already there.
            left := e - time.monotonic()
            -- Rounded up, and at most what an `i32` holds: the loop waits again for the rest.
            ms = i32(int(if (left.is_negative()) 0 else if (left.secs() >= 2000000) 0x7fffffff else left.millis() + 1))
        p := ws.WSAPOLLFD{fd=s, events=events, revents=0, _pad=0}
        c.blocking_begin()
        n := ws.WSAPoll(&p, 1, ms)
        c.blocking_end()
        if n > 0:
            return
        if n < 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        if end |e|:
            if time.monotonic() >= e:
                return error.TimedOut
