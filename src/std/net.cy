use meta
use c
use io
use os
use time

#[cond=meta.system() != .windows]
use lc 'libc'

-- The numbers and layouts that differ between the two, by one name.
#[cond=meta.system() == .macos]
use sys 'libc.macos.cy'

#[cond=meta.system() == .linux]
use sys 'libc.linux.cy'

#[cond=meta.system() == .windows]
use ws 'windows/ws2_32.cy'

#[cond=meta.system() == .windows]
use iph 'windows/iphlpapi.cy'

#[cond=meta.system() == .windows]
use kernel32 'windows/kernel32.cy'

#[cond=meta.system() == .windows]
use win32 'windows/windows.cy'

--| TCP connections, Unix domain sockets and UDP. For TCP, `connect` to a server, `listen` for clients, and `resolve` a
--| host name. Unix domain sockets have `connect_unix` and `listen_unix`, and UDP has `udp_bind`.
--|
--| ```cy
--| use net
--| use time
--|
--| conn := net.connect('whois.iana.org', 43, {timeout: time.seconds(5)})!
--| conn.write('example.com\r\n')!
--| print(str(conn.read_all()!))
--| ```
--|
--| The errors are those of `os.Error`:
--| - `HostNotFound` when the name has no address.
--| - `ConnectionRefused` when nothing listens on the port.
--| - `TimedOut` when a time limit runs out.
--| - `ConnectionReset` when the other side broke the connection.
--| - `Unreachable` when there is no route.
--| - `AddressInUse` for a port that is taken.
--|
--| WebAssembly has no sockets: the functions return `error.Unsupported` there.

-- A socket: a file descriptor on POSIX, a `SOCKET` on Windows. -1 when closed.
-type Socket = int

-type DWORD = switch meta.system():
    case .windows => win32.DWORD
    else => r32

--| How `connect` connects.
type ConnectOptions:
    --| The longest time to wait for the connection. It covers all the addresses of the host together. `none` waits as
    --| long as the OS does, often more than a minute.
    timeout ?time.Duration = none

--| A TCP connection. It is closed by `close` or when it goes out of scope. It is an `io.Reader`, so an
--| `io.Scanner` reads it a line at a time.
type Conn:
    with io.Reader
    with NoCopy
    -sock    Socket
    -timeout ?time.Duration = none
    -- The id of the cleanup that closes `sock` when the value is swept without `@deinit` (a panic, an interrupt or the
    -- end of the VM). 0 for none.
    -guard   int = 0

--| A socket that `accept`s connections. It is closed by `close` or when it goes out of scope.
type Listener:
    with NoCopy
    -sock    Socket
    -timeout ?time.Duration = none
    -- The id of the cleanup that closes `sock` when the value is swept without `@deinit` (a panic, an interrupt or the
    -- end of the VM). 0 for none.
    -guard   int = 0

--| Connects to `port` of `host`, which is a name, or an IPv4 or IPv6 address. The addresses of a name are tried one by
--| one until one connects. When none connects, the error of the last one is returned.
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
        return new_conn(sock)
    return last

--| Returns the IPv4 and IPv6 addresses of `host` as text: `'93.184.215.14'`,
--| `'2606:2800:21f:cb07:6820:80da:af6b:8b2c'`. When `host` is an address, it is returned in its shortest form.
--| `parse_ip` reads the results: a link-local IPv6 address comes without its zone (`%eth0`), unless `opts.zone` asks
--| for it.
fn resolve(host str) -> os.Error![]str:
    return resolve(host, {})

--| Returns the addresses of `host` as `resolve(host)` does, or only those of `opts.family` when it is given. A host
--| without an address of that version is `error.HostNotFound`. The system often puts IPv6 first. A scan or a probe of
--| one address may not want that, and can ask for IPv4: `resolve(host, {family: .ipv4})`.
fn resolve(host str, opts ResolveOptions) -> os.Error![]str:
    var res []str = {}
    for lookup(host, 0, false)! |&a|:
        text := a.text()
        if opts.family |f|:
            if is_ipv4(text) != (f == .ipv4):
                continue
        if opts.zone:
            text = a.host()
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
    --| Keeps the zone of a link-local IPv6 address, written as in `Datagram.host`: `fe80::1%en0`.
    zone   bool = false

--| Listens for connections on `port` of `host`. Use `'127.0.0.1'` for this computer alone, and `'0.0.0.0'` or `'::'`
--| for every network. Port 0 picks a free port, which `port()` tells.
fn listen(host str, port int) -> os.Error!Listener:
    check_port(port)!
    addrs := lookup(host, port, true)!
    var last os.Error = error.HostNotFound
    for addrs |&a|:
        sock := listen_addr(a) !else |err|:
            last = err
            continue
        return new_listener(sock)
    return last

--| Connects to the Unix domain socket at `path`, such as `/var/run/docker.sock`. The connection is a `Conn`, as a TCP
--| one is. It returns these errors, among others:
--| - `error.NotFound` when there is no such file.
--| - `error.ConnectionRefused` when nothing listens on it.
--| - `error.NameTooLong` for a path over the limit of the system: 103 bytes on macOS, 107 on Linux and Windows.
fn connect_unix(path str) -> os.Error!Conn:
    return connect_unix(path, {})

--| Connects as `connect_unix(path)` does. `opts.timeout` limits the wait when the server has too many connections
--| waiting for `accept`. Without a timeout, Linux waits for a place as long as it takes. macOS refuses at once.
fn connect_unix(path str, opts ConnectOptions) -> os.Error!Conn:
    addr := unix_addr(path)!
    var deadline ?time.Duration = none
    if opts.timeout |t|:
        if t.is_negative():
            return error.InvalidArgument
        deadline = time.monotonic() + t
    #if meta.system() == .windows:
        s := win_socket(int(ws.AF_UNIX), ws.SOCK_STREAM, 0)!
        if ws.connect(s, as *addr[0], i32(addr.len())) != 0:
            code := ws.WSAGetLastError()
            _ = ws.closesocket(s)
            var err os.Error = os.from_win32_error(int(code))
            -- Windows refuses the connection even when the path is not there. That is `NotFound` here, as on macOS and
            -- Linux.
            if err == error.ConnectionRefused:
                try:
                    _ = os.file_info(path)!
                else |info_err|:
                    if info_err == error.NotFound:
                        err = error.NotFound
            return err
        win_nonblocking(s)
        return new_conn(as[int] s)
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(int(lc.AF_UNIX))!
        -- Closes the socket when the wait below fails or stops.
        conn := new_conn(int(fd))
        flags := lc.fcntl(fd, lc.F_GETFL, lc.c_int(0))
        if deadline != none:
            _ = lc.fcntl(fd, lc.F_SETFL, flags || as[lc.c_int] lc.O_NONBLOCK)
        #if meta.system() == .macos:
            not_sock, again, in_progress := lc.macos.ENOTSOCK, lc.macos.EAGAIN, lc.macos.EINPROGRESS
        #else:
            not_sock, again, in_progress := lc.linux.ENOTSOCK, lc.linux.EAGAIN, lc.linux.EINPROGRESS
        while:
            c.blocking_begin()
            rc := lc.connect(fd, as *addr[0], lc.socklen_t(addr.len()))
            c.blocking_end()
            if rc == 0:
                nonblocking(int(fd))
                return move conn
            code := lc.errno()
            if code == lc.EINTR:
                continue
            if deadline |d|:
                -- Linux: no place in the queue of the server. Tries again until the time is up.
                if code == again or code == in_progress:
                    left := d - time.monotonic()
                    if left.is_negative():
                        return error.TimedOut
                    time.sleep(if (left < time.millis(10)) left else time.millis(10))
                    continue
            -- A file that is not a socket is `ConnectionRefused`: nothing listens there. Linux gives this error itself.
            return if (code == not_sock) error.ConnectionRefused else os.last_error()
    #else:
        return error.Unsupported

--| Listens for connections on a new Unix domain socket at `path`. It returns `error.AddressInUse` when the file is
--| already there, even when an earlier server left it. Remove such a file first when that is safe.
--| Closing the listener leaves the file, as in Python and Rust. Remove it with `os.remove_file` when the server is
--| done.
fn listen_unix(path str) -> os.Error!Listener:
    addr := unix_addr(path)!
    #if meta.system() == .windows:
        s := win_socket(int(ws.AF_UNIX), ws.SOCK_STREAM, 0)!
        if ws.bind(s, as *addr[0], i32(addr.len())) != 0 or ws.listen(s, ws.SOMAXCONN) != 0:
            code := ws.WSAGetLastError()
            _ = ws.closesocket(s)
            return os.from_win32_error(int(code))
        nonblocking(as[int] s)
        return new_listener(as[int] s)
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(int(lc.AF_UNIX))!
        if lc.bind(fd, as *addr[0], lc.socklen_t(addr.len())) != 0:
            err := os.last_error()
            _ = lc.close(fd)
            return err
        if lc.listen(fd, lc.c_int(Backlog)) != 0:
            err := os.last_error()
            _ = lc.close(fd)
            _ = os.remove_file(path)
            return err
        nonblocking(int(fd))
        return new_listener(int(fd))
    #else:
        return error.Unsupported

-- A `sockaddr_un` for `path`.
-fn unix_addr(path str) -> os.Error![]byte:
    if path.len() == 0 or path.contains('\x00'):
        return error.InvalidArgument
    #if meta.system() == .macos:
        -- `sun_len`, `sun_family` and 104 bytes of path with its NUL.
        if path.len() > 103:
            return error.NameTooLong
        var addr []byte = []byte(2 + path.len() + 1, 0)
        addr[0] = byte(addr.len())
        addr[1] = byte(1)
    #else:
        -- A 2-byte `sun_family` and 108 bytes of path with its NUL.
        if path.len() > 107:
            return error.NameTooLong
        var addr []byte = []byte(2 + path.len() + 1, 0)
        addr[0] = byte(1)
    for 0..path.len() |i|:
        addr[2 + i] = path[i]
    return addr

--| A UDP socket. `send_to` sends one datagram to an address, and `recv_from` receives one with the address that sent
--| it. The socket is closed by `close` or when it goes out of scope.
type UdpSocket:
    with NoCopy
    -sock    Socket
    -family  int
    -timeout ?time.Duration = none
    -- The id of the cleanup that closes `sock` when the value is swept without `@deinit` (a panic, an interrupt or the
    -- end of the VM). 0 for none.
    -guard   int = 0
    -- On Windows, the address of `WSARecvMsg` once `recv_from` asked for it.
    -recv_msg int = 0

--| A datagram that `recv_from` received: its `size` in the buffer and the address that sent it. A link-local IPv6
--| address has its zone (`fe80::1%en0`, or `fe80::1%12` on Windows), so `send_to` can answer to `host`.
type Datagram:
    size      int
    host      str
    port      int
    --| Whether the datagram was longer than the buffer, which holds its first `size` bytes.
    truncated bool = false
    --| Whether it was sent to a multicast group. False for a broadcast. Some protocols answer such a request
    --| differently or not at all (CoAP).
    multicast bool = false

--| The options of `udp_bind`.
type UdpOptions:
    --| Lets other sockets that ask for it too bind the same port. So several programs of one computer can be in the
    --| same multicast group. Each of them gets a datagram to the group, and only one gets a datagram to the computer.
    reuse_port bool = false

--| How a socket sends to a multicast group (`UdpSocket.set_multicast`).
type MulticastOptions:
    --| The network interface to send from: its name (`en0`), or its number as text, the only way on Windows. With `''`
    --| the system picks one.
    iface    str = ''
    --| How many routers may pass the datagram on, 0 to 255. With 1 it stays in the local network.
    hops     int = 1
    --| Whether the members on this computer get the datagram too. On Windows this counts on the socket that receives.
    loopback bool = true

--| Returns a UDP socket bound to `port` of `host`. Use `'127.0.0.1'` for this computer alone, and `'0.0.0.0'` or `'::'`
--| for every network. Port 0 picks a free port, which `port()` tells. A socket that only sends and reads the answers is
--| `udp_bind('0.0.0.0', 0)`. A name binds only the first of its addresses that can be bound. `udp_bind('localhost', 0)`
--| is often `::1`, which a datagram to `127.0.0.1` does not reach. Broadcast is allowed. It is like Rust's
--| `UdpSocket::bind` and Go's `net.ListenPacket`.
fn udp_bind(host str, port int) -> os.Error!UdpSocket:
    return udp_bind(host, port, {})!

fn udp_bind(host str, port int, opts UdpOptions) -> os.Error!UdpSocket:
    check_port(port)!
    addrs := lookup(host, port, true, true)!
    var last os.Error = error.HostNotFound
    for addrs |&a|:
        #if meta.system() == .windows:
            s := win_socket(a.family, ws.SOCK_DGRAM, ws.IPPROTO_UDP) !else |err|:
                last = err
                continue
            -- Lets an IPv6 socket take IPv4 too (`::ffff:a.b.c.d`). By default, Windows makes it IPv6 only.
            var off i32 = 0
            if a.family == int(ws.AF_INET6):
                _ = ws.setsockopt(s, ws.IPPROTO_IPV6, ws.IPV6_V6ONLY, as *off, 4)
            var on i32 = 1
            if opts.reuse_port:
                _ = ws.setsockopt(s, ws.SOL_SOCKET, ws.SO_REUSEADDR, as *on, 4)
            if ws.bind(s, as *a.bytes[0], i32(a.bytes.len())) != 0:
                last = os.from_win32_error(int(ws.WSAGetLastError()))
                _ = ws.closesocket(s)
                continue
            _ = ws.setsockopt(s, ws.SOL_SOCKET, ws.SO_BROADCAST, as *on, 4)
            -- `recv_from` learns the destination of a datagram.
            if a.family == int(ws.AF_INET6):
                _ = ws.setsockopt(s, ws.IPPROTO_IPV6, ws.IPV6_PKTINFO, as *on, 4)
            _ = ws.setsockopt(s, ws.IPPROTO_IP, ws.IP_PKTINFO, as *on, 4)
            win_nonblocking(s)
            return new_udp(as[int] s, a.family)
        #else meta.system() == .macos or meta.system() == .linux:
            fd := new_socket(a.family, lc.SOCK_DGRAM) !else |err|:
                last = err
                continue
            -- Lets an IPv6 socket take IPv4 too, whatever the system default is (Linux `bindv6only`).
            var off lc.c_int = 0
            #if meta.system() == .macos:
                if a.family == int(lc.macos.AF_INET6):
                    _ = lc.setsockopt(fd, lc.macos.IPPROTO_IPV6, lc.macos.IPV6_V6ONLY, as *off, 4)
            #else:
                if a.family == int(lc.linux.AF_INET6):
                    _ = lc.setsockopt(fd, lc.linux.IPPROTO_IPV6, lc.linux.IPV6_V6ONLY, as *off, 4)
            var on lc.c_int = 1
            if opts.reuse_port:
                -- As Go does for a multicast socket. macOS needs both. On Linux `SO_REUSEPORT` would spread the
                -- datagrams to this computer over the sockets, and a socket without it could not share the port.
                #if meta.system() == .macos:
                    _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_REUSEADDR, as *on, 4)
                    _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_REUSEPORT, as *on, 4)
                #else:
                    -- For port 0 it comes after the bind: before it, Linux can pick a port that a socket shares.
                    if port != 0:
                        _ = lc.setsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_REUSEADDR, as *on, 4)
            if lc.bind(fd, as *a.bytes[0], lc.socklen_t(a.bytes.len())) != 0:
                last = os.last_error()
                _ = lc.close(fd)
                continue
            -- Allows broadcast, as Go does. On macOS it also makes room for the largest datagram, which macOS otherwise
            -- limits to 9216 bytes.
            var room lc.c_int = 65535
            #if meta.system() == .macos:
                _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_BROADCAST, as *on, 4)
                _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_SNDBUF, as *room, 4)
            #else:
                _ = lc.setsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_BROADCAST, as *on, 4)
            -- `recv_from` learns the destination of a datagram.
            #if meta.system() == .macos:
                if a.family == int(lc.macos.AF_INET6):
                    _ = lc.setsockopt(fd, lc.macos.IPPROTO_IPV6, lc.macos.IPV6_RECVPKTINFO, as *on, 4)
                else:
                    _ = lc.setsockopt(fd, lc.macos.IPPROTO_IP, lc.macos.IP_PKTINFO, as *on, 4)
            #else:
                if a.family == int(lc.linux.AF_INET6):
                    _ = lc.setsockopt(fd, lc.linux.IPPROTO_IPV6, lc.linux.IPV6_RECVPKTINFO, as *on, 4)
                else:
                    _ = lc.setsockopt(fd, lc.linux.IPPROTO_IP, lc.linux.IP_PKTINFO, as *on, 4)
                if opts.reuse_port and port == 0:
                    _ = lc.setsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_REUSEADDR, as *on, 4)
                -- Without this, Linux also gives a socket the datagrams to groups that only other sockets joined.
                _ = lc.setsockopt(fd, lc.linux.IPPROTO_IP, lc.linux.IP_MULTICAST_ALL, as *off, 4)
                if a.family == int(lc.linux.AF_INET6):
                    _ = lc.setsockopt(fd, lc.linux.IPPROTO_IPV6, lc.linux.IPV6_MULTICAST_ALL, as *off, 4)
            nonblocking(int(fd))
            return new_udp(int(fd), a.family)
        #else:
            return error.Unsupported
    return last

--| Sends `data` as one datagram to `port` of `host`. A name is looked up each time, and its first address of the
--| version of the socket (IPv4 or IPv6) is used.
--| An IPv6 socket sends to an IPv4 address as `::ffff:a.b.c.d`, which a socket bound to `'::'` reaches. An IPv4 socket
--| has no way to an IPv6 address, and returns `error.HostNotFound`.
--| A datagram over 65507 bytes (over IPv4) is `error.InvalidArgument`.
fn (&UdpSocket) send_to(data str, host str, port int) -> os.Error!void:
    self.send_to(data.span(), host, port)!

--| Sends the bytes `data` as one datagram, as `send_to` with a `str` does.
fn (&UdpSocket) send_to(data [&const]byte, host str, port int) -> os.Error!void:
    if self.sock == -1 or port == 0:
        return error.InvalidArgument
    check_port(port)!
    var addrs []Addr = lookup(host, port, false, true)!
    var at int = -1
    for 0..addrs.len() |i|:
        if addrs[i].family == self.family:
            at = i
            break
    if at < 0 and self.family != int(AF_INET):
        -- An IPv4 address as IPv6, `::ffff:a.b.c.d`.
        addrs = lookup('::ffff:' + addrs[0].text(), port, false, true)!
        if addrs[0].family == self.family:
            at = 0
    if at < 0:
        return error.HostNotFound
    dst := &addrs[at]
    #if meta.system() == .windows:
        len := if (data.len() > 0x7fffffff) 0x7fffffff else data.len()
        end := deadline(self.timeout)
        while:
            n := ws.sendto(ws.SOCKET(self.sock), as data.ptr(), i32(len), 0, as *dst.bytes[0], i32(dst.bytes.len()))
            if n != ws.SOCKET_ERROR:
                return
            code := int(ws.WSAGetLastError())
            -- WSAEMSGSIZE: longer than a datagram can be.
            if code == 10040:
                return error.InvalidArgument
            if DWORD(code) != win32.WSAEWOULDBLOCK:
                return os.from_win32_error(code)
            win_wait_until(ws.SOCKET(self.sock), ws.POLLWRNORM, end)!
    #else meta.system() == .macos or meta.system() == .linux:
        end := deadline(self.timeout)
        while:
            n := lc.sendto(lc.c_int(self.sock), as data.ptr(), lc.size_t(data.len()), dontwait(), as *dst.bytes[0],
                lc.socklen_t(dst.bytes.len()))
            if n >= 0:
                return
            code := lc.errno()
            #if meta.system() == .macos:
                too_big := code == lc.macos.EMSGSIZE
            #else:
                too_big := code == lc.linux.EMSGSIZE
            if too_big:
                return error.InvalidArgument
            if would_block(code):
                wait_until(lc.c_int(self.sock), lc.POLLOUT, end)!
            else code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

--| Waits for one datagram, puts it into `buf` and returns its length and the address that sent it. A datagram
--| longer than `buf` is cut to fit (`Datagram.truncated`), and a `buf` of 65535 bytes holds any datagram. When the time of `set_timeout` is
--| up, it returns `error.TimedOut`.
fn (&UdpSocket) recv_from(buf [&]byte) -> os.Error!Datagram:
    if self.sock == -1:
        return error.InvalidArgument
    from := [128]byte(0)
    -- Room for the destination, the one thing that the socket asked for.
    control := [128]byte(0)
    #if meta.system() == .windows:
        recv := self.recv_msg_fn()!
        len := if (buf.length > 0x7fffffff) 0x7fffffff else buf.length
        end := deadline(self.timeout)
        while:
            data := ws.WSABUF{len: r32(len), buf: as buf.base}
            msg := ws.WSAMSG{name: as *from[0], namelen: 128, buffers: &data, buffer_count: 1,
                control: ws.WSABUF{len: 128, buf: as *control[0]}, flags: 0}
            var got DWORD = 0
            truncated := false
            if recv(ws.SOCKET(self.sock), &msg, &got, none, none) == ws.SOCKET_ERROR:
                code := int(ws.WSAGetLastError())
                -- WSAECONNRESET: an earlier `send_to` reached a closed port. Not an error of this datagram.
                if code == 10054:
                    continue
                if DWORD(code) == win32.WSAEWOULDBLOCK:
                    win_wait_until(ws.SOCKET(self.sock), ws.POLLRDNORM, end)!
                    continue
                -- WSAEMSGSIZE: the datagram was longer than `buf`, which holds its start.
                if code != 10040:
                    return os.from_win32_error(code)
                got = DWORD(len)
                truncated = true
            d := datagram(int(got), from, int(msg.namelen))
            d.truncated = truncated or (msg.flags && ws.MSG_TRUNC) != 0
            d.multicast = to_multicast(control, int(msg.control.len))
            return d
    #else meta.system() == .macos or meta.system() == .linux:
        end := deadline(self.timeout)
        while:
            data := lc.iovec{base: as buf.base, len: lc.size_t(buf.length)}
            msg := sys.msghdr{name: as *from[0], namelen: 128, iov: as *data, iovlen: 1,
                control: as *control[0], controllen: 128, flags: 0}
            n := lc.recvmsg(lc.c_int(self.sock), as *msg, dontwait())
            if n >= 0:
                d := datagram(int(n), from, int(msg.namelen))
                d.truncated = (msg.flags && sys.MSG_TRUNC) != 0
                d.multicast = to_multicast(control, int(msg.controllen))
                return d
            code := lc.errno()
            if would_block(code):
                wait_until(lc.c_int(self.sock), lc.POLLIN, end)!
            else code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-- The address of `WSARecvMsg`, the only call of Winsock that tells the destination of a datagram.
#[cond=meta.system() == .windows]
-fn (&UdpSocket) recv_msg_fn() -> os.Error!ws.RecvMsgFn:
    if self.recv_msg == 0:
        -- `WSAID_WSARECVMSG`: f689d7c8-6f1f-436b-8a53-e54fe351c322.
        id := [16]byte{0xc8, 0xd7, 0x89, 0xf6, 0x1f, 0x6f, 0x6b, 0x43, 0x8a, 0x53, 0xe5, 0x4f, 0xe3, 0x51, 0xc3, 0x22}
        var got DWORD = 0
        var found Ptr[void] = none
        if ws.WSAIoctl(ws.SOCKET(self.sock), ws.SIO_GET_EXTENSION_FUNCTION_POINTER, as *id[0], 16, as *found, 8, &got, none, none) != 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        self.recv_msg = as[int] found
    return as[ws.RecvMsgFn] as[Ptr[void]] self.recv_msg

-- Whether the control messages in the first `len` bytes of `control` name a multicast destination (`IP_PKTINFO`,
-- `IPV6_PKTINFO`).
#[cond=meta.system() == .windows or meta.system() == .macos or meta.system() == .linux]
-fn to_multicast(control [128]byte, len int) -> bool:
    -- `head` is the size of the head of a control message, and `ip4` the offset of the address in `IP_PKTINFO`.
    #if meta.system() == .windows:
        head, align, ip4 := 16, 8, 0
        kind4, kind6 := int(ws.IP_PKTINFO), int(ws.IPV6_PKTINFO)
        level6 := int(ws.IPPROTO_IPV6)
    #else:
        head, align, ip4 := sys.CMSG_HEAD, sys.CMSG_ALIGN, 8
        kind4, kind6 := int(sys.IP_PKTINFO), int(sys.IPV6_PKTINFO)
        level6 := int(sys.IPPROTO_IPV6)
    at := 0
    while at + head <= len:
        -- The length with the head is the first number, and the level and the type are the last two.
        size := int((as[Ptr[r32]] *control[at]).*)
        level := int((as[Ptr[i32]] *control[at + head - 8]).*)
        kind := int((as[Ptr[i32]] *control[at + head - 4]).*)
        if size < head or at + size > len:
            return false
        data := at + head
        if level == level6 and kind == kind6 and size >= head + 16:
            return is_group6(*control[data])
        if level == 0 and kind == kind4 and size >= head + ip4 + 4:
            return (control[data + ip4] && 0xf0) == 0xe0
        at += (size + align - 1) / align * align
    return false

-- Whether the 16 bytes at `ip` are a multicast address: `ff00::/8`, or `224.0.0.0/4` as `::ffff:a.b.c.d`.
-fn is_group6(ip Ptr[byte]) -> bool:
    if ip[0] == 0xff:
        return true
    for 0..10 |i|:
        if ip[i] != 0:
            return false
    return ip[10] == 0xff and ip[11] == 0xff and (ip[12] && 0xf0) == 0xe0

-- The `Datagram` of `n` bytes from the `sockaddr` in `from`.
-fn datagram(n int, from [128]byte, from_len int) -> Datagram:
    if from_len < 16:
        return {size: n, host: '', port: 0}
    #if meta.system() == .macos:
        family := int(from[1])
    #else:
        family := int(from[0]) || (int(from[1]) << 8)
    var bytes []byte = []byte(from_len, 0)
    for 0..from_len |i|:
        bytes[i] = from[i]
    a := Addr{family: family, bytes: bytes}
    return {size: n, host: a.host(), port: (int(from[2]) << 8) || int(from[3])}

--| Joins the multicast group `group`, such as `224.0.1.187` or `ff02::fd`: `recv_from` then gets the datagrams that are
--| sent to the group and the port of the socket. The network interface `iface` is a name (`en0`), or a number as text,
--| the only way on Windows. Without it, or with `''`, the system picks one. A group with a zone (`ff02::fd%en0`) names
--| its interface itself.
--|
--| Bind the socket to every address of the version of the group: `'0.0.0.0'` for IPv4 and `'::'` for IPv6. A group of
--| the other version and an address that is not a group are `error.InvalidArgument`. An interface that is not there is
--| `error.NotFound`. A group that the socket is in already is `error.AddressInUse`. The socket leaves its groups when it
--| closes.
fn (&UdpSocket) join_group(group str) -> os.Error!void:
    self.change_group(group, '', true)!

fn (&UdpSocket) join_group(group str, iface str) -> os.Error!void:
    self.change_group(group, iface, true)!

--| Leaves a group that `join_group` joined, with the same arguments. A group that it is not in is `error.Unreachable`.
fn (&UdpSocket) leave_group(group str) -> os.Error!void:
    self.change_group(group, '', false)!

fn (&UdpSocket) leave_group(group str, iface str) -> os.Error!void:
    self.change_group(group, iface, false)!

-fn (&UdpSocket) change_group(group str, iface str, join bool) -> os.Error!void:
    if self.sock == -1 or is_name(group):
        return error.InvalidArgument
    name := iface
    ip := group
    if group.index('%') |at|:
        name = group[at + 1..]
        if iface != '' or name == '':
            return error.InvalidArgument
        ip = group[..at]
    a := look_up(ip, 0, false, true)![0]
    ip6 := self.family != int(AF_INET)
    is_group := if (ip6) a.bytes.len() >= 28 and a.bytes[8] == 0xff else (a.bytes[4] && 0xf0) == 0xe0
    if a.family != self.family or !is_group:
        return error.InvalidArgument
    index := iface_index(name)!
    -- A `group_req`: the interface, and the address in the room of a `sockaddr_storage`. It is the same for both
    -- versions on every platform.
    req := [136]byte(0)
    (as[Ptr[r32]] *req[0]).* = index
    #if meta.system() == .windows:
        for 0..a.bytes.len() |i|:
            req[8 + i] = a.bytes[i]
        opt := if (join) ws.MCAST_JOIN_GROUP else ws.MCAST_LEAVE_GROUP
        self.set_option(int(if (ip6) ws.IPPROTO_IPV6 else ws.IPPROTO_IP), int(opt), *req[0], 136) !else |err|:
            -- `WSAEINVAL`: the arguments were checked above, so the socket is in the group already.
            if join and err == error.InvalidArgument:
                return error.AddressInUse
            return err
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .macos:
            -- `MCAST_JOIN_GROUP` of macOS does not pick an interface. The older options do: they take the address (at 4
            -- in a `sockaddr_in`, at 8 in a `sockaddr_in6`) with a zero after it.
            if index == 0:
                old := [20]byte(0)
                n := if (ip6) 16 else 4
                for 0..n |i|:
                    old[i] = a.bytes[(if (ip6) 8 else 4) + i]
                if ip6:
                    opt := if (join) sys.IPV6_JOIN_GROUP else sys.IPV6_LEAVE_GROUP
                    self.set_option(int(sys.IPPROTO_IPV6), int(opt), *old[0], 20)!
                else:
                    opt := if (join) sys.IP_ADD_MEMBERSHIP else sys.IP_DROP_MEMBERSHIP
                    self.set_option(int(sys.IPPROTO_IP), int(opt), *old[0], 8)!
                return
        for 0..a.bytes.len() |i|:
            req[sys.GROUP_REQ_ADDR + i] = a.bytes[i]
        opt := if (join) sys.MCAST_JOIN_GROUP else sys.MCAST_LEAVE_GROUP
        self.set_option(int(if (ip6) sys.IPPROTO_IPV6 else sys.IPPROTO_IP), int(opt), *req[0], sys.GROUP_REQ_ADDR + 128)!
    #else:
        return error.Unsupported

--| Sets how `send_to` sends to a multicast group: the interface, the number of hops and whether this computer gets the
--| datagrams too. It sets all three, so an option that is left out goes back to its default. It counts for groups of the
--| version of the socket: send to an IPv4 group from a socket on `'0.0.0.0'`, not on `'::'`.
fn (&UdpSocket) set_multicast(opts MulticastOptions) -> os.Error!void:
    if self.sock == -1 or opts.hops < 0 or opts.hops > 255:
        return error.InvalidArgument
    index := iface_index(opts.iface)!
    ip6 := self.family != int(AF_INET)
    var hops i32 = i32(opts.hops)
    var loopback i32 = if (opts.loopback) 1 else 0
    #if meta.system() == .windows:
        level := int(if (ip6) ws.IPPROTO_IPV6 else ws.IPPROTO_IP)
        if ip6:
            self.set_option(level, int(ws.IPV6_MULTICAST_IF), as *index, 4)!
            self.set_option(level, int(ws.IPV6_MULTICAST_HOPS), as *hops, 4)!
            self.set_option(level, int(ws.IPV6_MULTICAST_LOOP), as *loopback, 4)!
        else:
            -- An interface is the address `0.0.0.0` plus its number, in network order.
            at := [4]byte{byte(int(index) >> 24 && 0xff), byte(int(index) >> 16 && 0xff), byte(int(index) >> 8 && 0xff), byte(int(index) && 0xff)}
            self.set_option(level, int(ws.IP_MULTICAST_IF), *at[0], 4)!
            self.set_option(level, int(ws.IP_MULTICAST_TTL), as *hops, 4)!
            self.set_option(level, int(ws.IP_MULTICAST_LOOP), as *loopback, 4)!
    #else meta.system() == .macos or meta.system() == .linux:
        level := int(if (ip6) sys.IPPROTO_IPV6 else sys.IPPROTO_IP)
        if ip6:
            self.set_option(level, int(sys.IPV6_MULTICAST_IF), as *index, 4)!
            self.set_option(level, int(sys.IPV6_MULTICAST_HOPS), as *hops, 4)!
            self.set_option(level, int(sys.IPV6_MULTICAST_LOOP), as *loopback, 4)!
        else:
            -- An `ip_mreqn`: a group and an address, which do not count here, and the interface.
            req := [3]r32{0, 0, index}
            self.set_option(level, int(sys.IP_MULTICAST_IF), as *req[0], 12)!
            self.set_option(level, int(sys.IP_MULTICAST_TTL), as *hops, 4)!
            self.set_option(level, int(sys.IP_MULTICAST_LOOP), as *loopback, 4)!
    #else:
        return error.Unsupported

-fn (&UdpSocket) set_option(level int, name int, val Ptr[void], len int) -> os.Error!void:
    #if meta.system() == .windows:
        if ws.setsockopt(ws.SOCKET(self.sock), i32(level), i32(name), val, i32(len)) != 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
    #else meta.system() == .macos or meta.system() == .linux:
        if lc.setsockopt(lc.c_int(self.sock), lc.c_int(level), lc.c_int(name), val, lc.socklen_t(len)) != 0:
            -- Linux has no interface to pick, on a computer without a network.
            if lc.errno() == lc.ENODEV:
                return error.Unreachable
            return os.last_error()

-- The number of the interface `iface`, a name or a number as text. 0 for `''`, which leaves the choice to the system.
-fn iface_index(iface str) -> os.Error!r32:
    if iface == '':
        return 0
    n := int.parse(iface) !else -1
    if n > 0 and n <= 0xffffffff:
        #if meta.system() == .macos or meta.system() == .linux:
            found := [16]byte(0)
            if lc.if_indextoname(r32(n), *found[0]) == none:
                return error.NotFound
        #else meta.system() == .windows:
            found := [iph.NameSize]byte(0)
            if iph.if_indextoname(r32(n), *found[0]) == none:
                return error.NotFound
        return r32(n)
    if iface.contains('\x00'):
        return error.InvalidArgument
    #if meta.system() == .macos or meta.system() == .linux:
        name := str.initz(iface)
        index := lc.if_nametoindex(name.ptr)
        if index == 0:
            return error.NotFound
        return index
    #else:
        return error.InvalidArgument

--| The port that the socket is bound to, even when `udp_bind` was given 0.
fn (&UdpSocket) port() -> int:
    return sock_port(self.sock)

--| Sets the longest time that a `recv_from` or a `send_to` waits. `none`, the value at the start, waits as long as it
--| takes.
fn (&UdpSocket) set_timeout(timeout ?time.Duration) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    check_timeout(timeout)!
    self.timeout = timeout

--| Closes the socket. Closing it again does nothing.
fn (&UdpSocket) close():
    if self.sock != -1:
        os._socket_unguard(self.guard)
        sock_close(self.sock)
        self.sock = -1

fn (&UdpSocket) @deinit():
    self.close()

--| A socket is sent to another thread (`spawn`) as a new handle to the same socket, as a `Conn` is.
fn (&UdpSocket) @send(dst Thread) -> UdpSocket:
    sock := sock_dup(self.sock)
    return UdpSocket{sock: sock, family: self.family, timeout: self.timeout, guard: os._socket_guard_for(dst, sock)}

--| A host and a port: `example.com:43`, `[::1]:8080`.
type HostPort:
    with Display
    host str
    port int

--| Returns `host:port`, with the host in brackets when it is an IPv6 address (`[::1]:8080`), as `join_host_port` does.
fn (&HostPort) text() -> str:
    return join_host_port(self.host, self.port)

--| Joins a host and a port into `host:port`, with an IPv6 address in brackets: `[::1]:8080`.
fn join_host_port(host str, port int) -> str:
    if host.contains(':'):
        return '[%{host}]:%{port}'
    return '%{host}:%{port}'

--| Splits `host:port` or `[ipv6]:port`, as Go's `SplitHostPort` does. A host in brackets may be any host (`[::1]:80`,
--| `[example.com]:22`), and a host may be empty (`:80`, `[]:80`). These are `error.InvalidArgument`:
--| - a missing port
--| - a port that is not digits from 0 to 65535
--| - a bare IPv6 address (`::1:80`, more than one colon)
--| - stray brackets
fn split_host_port(s str) -> os.Error!HostPort:
    return split_host_port_or(s, none)

--| Splits an address as `split_host_port` without a default does, but the port may be left out and is then
--| `default_port`. So `example.com`, `[::1]` and a bare IPv6 address (`2001:db8::1`, `fe80::1%eth0`) are on that port.
--| A bare IPv6 address is hex digits, colons and dots, and can have a zone. An empty text is `error.InvalidArgument`.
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
                -- `::1:80` is not read as an address and a port: an IPv6 address with a port needs brackets.
                if default_port == none or !is_bare_ipv6(s):
                    return error.InvalidArgument
                host = s
                rest = ''
    if rest.len() == 0:
        return HostPort{host: host, port: default_port ?else return error.InvalidArgument}
    digits := rest[1..]
    if digits.len() == 0:
        return error.InvalidArgument
    for 0..digits.len() |i|:
        if digits[i] < '0' or digits[i] > '9':
            return error.InvalidArgument
    -- Leading zeros are allowed, as in Go (`0080`). More digits than a port has are out of range.
    significant := digits.trim_left('0')
    if significant.len() > 5:
        return error.InvalidArgument
    port := if (significant.len() == 0) 0 else int.parse(significant) !else return error.InvalidArgument
    check_port(port)!
    return HostPort{host: host, port: port}

-- Whether `s` is an IPv6 address without brackets: 8 groups of 1 to 4 hex digits, or fewer with one `::`. The last two
-- groups may be an IPv4 address (`::ffff:1.2.3.4`), and a zone may follow after `%` (`fe80::1%eth0`).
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

-- IP addresses.

--| An IP address of version 4 or 6, made by `parse_ip`: `net.parse_ip('192.0.2.1')!`, `net.parse_ip('2001:db8::1')!`.
--| Addresses compare by version first, every IPv4 address before every IPv6 one, and then by value. So a list of them
--| sorts in address order, and a sorted list of ranges can be searched. `add(n)` steps `n` addresses on, and
--| `prefix(bits)` gives the network of the address.
type IpAddr:
    with Display
    -- The 128 bits of an IPv6 address, high half first. An IPv4 address is in the low 32 bits.
    -hi r64
    -lo r64
    -v4 bool

--| Reads an IPv4 address in four decimal parts (`192.0.2.1`) or an IPv6 address in groups of hex digits
--| (`2001:db8::1`, `::ffff:192.0.2.1`). Anything else is `error.InvalidArgument`, as in Go's `netip`. That includes a
--| zone (`fe80::1%eth0`), and a part of an IPv4 address with a leading zero (`01`), which some programs read as octal.
fn parse_ip(text str) -> os.Error!IpAddr:
    if text.contains(':'):
        return parse_ipv6(text)
    return IpAddr{hi: 0, lo: parse_ipv4_bits(text)!, v4: true}

-fn parse_ipv4_bits(text str) -> os.Error!r64:
    -- One pass over the bytes: this runs for each line of a large file of addresses.
    var bits r64 = 0
    parts, digits, part := 0, 0, 0
    for 0..text.len() |i|:
        b := text[i]
        if b == '.':
            if digits == 0 or parts == 3:
                return error.InvalidArgument
            bits = (bits << 8) || r64(part)
            parts, digits, part = parts + 1, 0, 0
            continue
        if b < '0' or b > '9':
            return error.InvalidArgument
        -- A leading zero (`01`) is read as octal by some programs.
        if digits == 1 and part == 0:
            return error.InvalidArgument
        part = part * 10 + int(b - '0')
        digits += 1
        if part > 255:
            return error.InvalidArgument
    if digits == 0 or parts != 3:
        return error.InvalidArgument
    return (bits << 8) || r64(part)

-fn parse_ipv6(text str) -> os.Error!IpAddr:
    -- The groups before `::` go to the front and those after it to the back.
    groups := [8]int(0)
    n := 0
    gap := -1
    i := 0
    len := text.len()
    if len >= 2 and text[0] == ':' and text[1] == ':':
        gap = 0
        i = 2
    while i < len:
        if n == 8:
            return error.InvalidArgument
        -- An IPv4 address in the last two groups: `::ffff:192.0.2.1`.
        start := i
        value, digits := 0, 0
        while i < len and text[i] != ':':
            b := text[i]
            if b == '.':
                if n > 6:
                    return error.InvalidArgument
                v4 := parse_ipv4_bits(text[start..])!
                groups[n] = int(v4 >> 16)
                groups[n + 1] = int(v4 && 0xffff)
                n += 2
                i = len
                digits = -1
                break
            d := if (b >= '0' and b <= '9') int(b - '0')
                else if (b >= 'a' and b <= 'f') int(b - 'a') + 10
                else if (b >= 'A' and b <= 'F') int(b - 'A') + 10
                else -1
            if d < 0 or digits == 4:
                return error.InvalidArgument
            value = value * 16 + d
            digits += 1
            i += 1
        if digits == -1:
            break
        if digits == 0:
            return error.InvalidArgument
        groups[n] = value
        n += 1
        if i < len:
            -- At a colon: `::` once, or one colon before another group.
            i += 1
            if i < len and text[i] == ':':
                if gap >= 0:
                    return error.InvalidArgument
                gap = n
                i += 1
            else i == len:
                return error.InvalidArgument
    -- `::` stands for one group of zeros or more.
    if (gap < 0 and n != 8) or (gap >= 0 and n > 7):
        return error.InvalidArgument
    if gap >= 0:
        moved := n - gap
        for 0..moved |k|:
            groups[7 - k] = groups[n - 1 - k]
        for gap..8 - moved |k|:
            groups[k] = 0
    var hi r64 = 0
    var lo r64 = 0
    for 0..4 |k|:
        hi = (hi << 16) || r64(groups[k])
        lo = (lo << 16) || r64(groups[k + 4])
    return IpAddr{hi: hi, lo: lo, v4: false}

--| Whether this is an IPv4 address.
fn (&IpAddr) is_ipv4() -> bool:
    return self.v4

--| The version of the address.
fn (&IpAddr) family() -> Family:
    return if (self.v4) .ipv4 else .ipv6

--| Whether it is a multicast group: `224.0.0.0/4`, also as `::ffff:a.b.c.d`, or `ff00::/8`.
fn (&IpAddr) is_multicast() -> bool:
    if self.v4 or (self.hi == 0 and self.lo >> 32 == 0xffff):
        return (self.lo >> 28 && 0xf) == 0xe
    return self.hi >> 56 == 0xff

--| Returns the address as text, such as `192.0.2.1` or `2001:db8::1`. An IPv6 address is in the short form of RFC 5952:
--| in lower case, with the longest run of zero groups as `::`. An IPv4-mapped one is `::ffff:192.0.2.1`.
fn (&IpAddr) text() -> str:
    if self.v4:
        return ipv4_text(self.lo)
    if self.hi == 0 and (self.lo >> 32) == 0xffff:
        return '::ffff:' + ipv4_text(self.lo && 0xffffffff)
    var groups []int = {}
    for 0..4 |i|:
        groups += int((self.hi >> r64(48 - 16 * i)) && 0xffff)
    for 0..4 |i|:
        groups += int((self.lo >> r64(48 - 16 * i)) && 0xffff)
    -- The longest run of two or more zero groups. Of runs of the same length, the first.
    best, best_len := -1, 0
    i := 0
    while i < 8:
        if groups[i] != 0:
            i += 1
            continue
        start := i
        while i < 8 and groups[i] == 0:
            i += 1
        if i - start > best_len and i - start >= 2:
            best, best_len = start, i - start
    var res str = ''
    for 0..8 |j|:
        if best >= 0 and j >= best and j < best + best_len:
            if j == best:
                res += '::'
            continue
        if res.len() > 0 and !res.ends_with(':'):
            res += ':'
        res += groups[j].fmt(.hex)
    return res

-fn ipv4_text(bits r64) -> str:
    return '%{int(bits >> 24)}.%{int((bits >> 16) && 0xff)}.%{int((bits >> 8) && 0xff)}.%{int(bits && 0xff)}'

fn (&IpAddr) `<`(o IpAddr) -> bool:
    return ip_cmp(self.*, o) < 0

fn (&IpAddr) `<=`(o IpAddr) -> bool:
    return ip_cmp(self.*, o) <= 0

fn (&IpAddr) `>`(o IpAddr) -> bool:
    return ip_cmp(self.*, o) > 0

fn (&IpAddr) `>=`(o IpAddr) -> bool:
    return ip_cmp(self.*, o) >= 0

-fn ip_cmp(a IpAddr, b IpAddr) -> int:
    if a.v4 != b.v4:
        return if (a.v4) -1 else 1
    if a.hi != b.hi:
        return if (a.hi < b.hi) -1 else 1
    if a.lo != b.lo:
        return if (a.lo < b.lo) -1 else 1
    return 0

--| Returns the address `n` addresses on, or back for a negative `n`, as Python's `ip + n` does. Past the first or the
--| last address of the version, it returns `none`.
fn (&IpAddr) add(n int) -> ?IpAddr:
    if self.v4:
        -- `n` first, so that the sum stays in the range of `int`.
        if n > 0xffffffff or n < -0xffffffff:
            return none
        v := int(self.lo) + n
        if v < 0 or v > 0xffffffff:
            return none
        return IpAddr{hi: 0, lo: r64(v), v4: true}
    if n >= 0:
        lo := self.lo + r64(n)
        carry := lo < self.lo
        if carry and self.hi == ~r64(0):
            return none
        return IpAddr{hi: if (carry) self.hi + 1 else self.hi, lo: lo, v4: false}
    -- The magnitude of `n`, correct even for the smallest `int`.
    m := ~r64(n) + 1
    lo := self.lo - m
    borrow := lo > self.lo
    if borrow and self.hi == 0:
        return none
    return IpAddr{hi: if (borrow) self.hi - 1 else self.hi, lo: lo, v4: false}

--| Returns the network of the address with a prefix of `bits` bits. The other bits of the address are cleared:
--| `ip.prefix(24)` of `192.0.2.7` is `192.0.2.0/24`. `bits` is from 0 to 32 for IPv4 and from 0 to 128 for IPv6. Any
--| other value is `error.InvalidArgument`.
fn (&IpAddr) prefix(bits int) -> os.Error!Prefix:
    max := if (self.v4) 32 else 128
    if bits < 0 or bits > max:
        return error.InvalidArgument
    if self.v4:
        return Prefix{addr: IpAddr{hi: 0, lo: self.lo && top_bits(32 + bits), v4: true}, nbits: bits}
    hi_bits := if (bits > 64) 64 else bits
    lo_bits := if (bits > 64) bits - 64 else 0
    return Prefix{addr: IpAddr{hi: self.hi && top_bits(hi_bits), lo: self.lo && top_bits(lo_bits), v4: false}, nbits: bits}

-- A 64-bit mask with the top `n` bits set.
-fn top_bits(n int) -> r64:
    if n <= 0:
        return 0
    if n >= 64:
        return ~r64(0)
    return ~(~r64(0) >> r64(n))

--| A network, such as `192.0.2.0/24` or `2001:db8::/32`. It is an address and the number of its leading bits that are
--| the same for every address of the network. `parse_prefix` and `IpAddr.prefix` make one.
type Prefix:
    with Display
    -addr IpAddr
    -nbits int

--| Reads a network as `address/bits`: `10.0.0.0/8`, `2001:db8::/32`. The bits of the address past the prefix are
--| cleared (`10.1.2.3/8` is `10.0.0.0/8`). A bad address or a count of bits out of range is
--| `error.InvalidArgument`.
fn parse_prefix(text str) -> os.Error!Prefix:
    slash := text.index('/') ?else return error.InvalidArgument
    digits := text[slash + 1..]
    if digits.len() == 0 or digits.len() > 3 or (digits.len() > 1 and digits[0] == '0'):
        return error.InvalidArgument
    for 0..digits.len() |i|:
        if digits[i] < '0' or digits[i] > '9':
            return error.InvalidArgument
    return parse_ip(text[0..slash])!.prefix(int.parse(digits) !else return error.InvalidArgument)

--| The number of leading bits.
fn (&Prefix) bits() -> int:
    return self.nbits

--| The first address of the network.
fn (&Prefix) first() -> IpAddr:
    return self.addr

--| The last address of the network.
fn (&Prefix) last() -> IpAddr:
    a := self.addr
    if a.v4:
        return IpAddr{hi: 0, lo: a.lo || (~top_bits(32 + self.nbits) && 0xffffffff), v4: true}
    hi_bits := if (self.nbits > 64) 64 else self.nbits
    lo_bits := if (self.nbits > 64) self.nbits - 64 else 0
    return IpAddr{hi: a.hi || ~top_bits(hi_bits), lo: a.lo || ~top_bits(lo_bits), v4: false}

--| Whether `ip` is in the network: of the same version, between `first()` and `last()`.
fn (&Prefix) contains(ip IpAddr) -> bool:
    return ip.v4 == self.addr.v4 and ip >= self.first() and ip <= self.last()

--| Returns the network as text: `address/bits`.
fn (&Prefix) text() -> str:
    return '%{self.addr}/%{self.nbits}'

-fn check_port(port int) -> os.Error!void:
    if port < 0 or port > 65535:
        return error.InvalidArgument

-- The time for one of the `n` addresses that are left, out of `rest`. As in Go, it is an even share, but at least
-- 2 seconds when there is that much. So an address that does not answer (IPv6 without a route) leaves time for the
-- next ones, and a slow one still has a chance.
-fn share(rest time.Duration, n int) -> time.Duration:
    if n <= 1 or rest.secs() > 1000000000:
        return rest
    part := time.nanos((rest.secs() * 1000000000 + rest.subsec_nanos()) / n)
    min := if (rest < time.seconds(2)) rest else time.seconds(2)
    return if (part < min) min else part

-- Connection.

--| Reads into `buf` and returns the number of bytes read. It is 0 when the other side has closed the connection.
--| Otherwise it is as many as have arrived, which can be fewer than `buf` holds. When the time of `set_timeout` is up,
--| `read` returns `error.TimedOut`.
fn (&Conn) read(buf [&]byte) -> os.Error!int:
    if self.sock == -1:
        return error.InvalidArgument
    if buf.length == 0:
        return 0
    return sock_recv(&self.sock, buf, self.timeout)

--| Reads what has already arrived, without waiting: the number of bytes put into `buf`, 0 when the other side has
--| closed the connection, and `none` when nothing has arrived. A pool uses it to see that an idle connection is still
--| open before it lends it out. It is like Tokio's `try_read` and a `recv` with `MSG_DONTWAIT`. An empty `buf` is
--| `error.InvalidArgument`, since it could not tell the end from nothing.
fn (&Conn) try_read(buf [&]byte) -> os.Error!?int:
    if self.sock == -1 or buf.length == 0:
        return error.InvalidArgument
    return sock_try_recv(self.sock, buf)

--| The address of the other side: an IP address and a port, such as `127.0.0.1` and 52114. A link-local IPv6 address
--| has its zone. The other side of a Unix socket has the host `''` and the port 0. A server behind a proxy gets the
--| address of the proxy: the proxy tells the client's in a header, such as `X-Forwarded-For`.
fn (&Conn) peer() -> os.Error!HostPort:
    if self.sock == -1:
        return error.InvalidArgument
    buf := [128]byte(0)
    #if meta.system() == .windows:
        var len i32 = 128
        if ws.getpeername(ws.SOCKET(self.sock), as *buf[0], &len) != 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        return host_port(buf, int(len))
    #else meta.system() == .macos or meta.system() == .linux:
        var len lc.socklen_t = 128
        if lc.getpeername(lc.c_int(self.sock), as *buf[0], &len) != 0:
            return os.last_error()
        return host_port(buf, int(len))
    #else:
        return error.Unsupported

-- The host and port of a socket address that the system filled in.
-fn host_port(buf [128]byte, len int) -> HostPort:
    #if meta.system() == .macos:
        family := int(buf[1])
    #else:
        family := int(buf[0]) || (int(buf[1]) << 8)
    -- `AF_UNIX` is 1 on every platform.
    if family == 1:
        return HostPort{host: '', port: 0}
    d := datagram(0, buf, len)
    -- An IPv4 client of a listener on `::` comes as `::ffff:127.0.0.1`. It is told as the IPv4 address, as Go does.
    host := d.host.strip_prefix('::ffff:') ?else d.host
    if !host.contains('.'):
        host = d.host
    return HostPort{host: host, port: d.port}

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

fn (&Conn) write(buf [&const]byte) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    i := 0
    while i < buf.len():
        i += sock_send(&self.sock, buf[i..], self.timeout)!

--| Sets the longest time that a `read` or a `write` waits. A big `write` can take several `send`s, and the time starts
--| anew for each. `none`, the value at the start, waits as long as it takes.
--| The time belongs to this handle: a connection that `spawn` moved keeps the time it had.
fn (&Conn) set_timeout(timeout ?time.Duration) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    check_timeout(timeout)!
    self.timeout = timeout

--| Ends the writing side: the other side reads what was written and then the end, as after `close`. This side can still
--| read what the other one sends. A `write` after it is an error.
--| Python calls this `shutdown(SHUT_WR)`, Go `CloseWrite`.
fn (&Conn) close_write() -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    sock_close_write(self.sock)!

--| Closes the connection. Closing it again does nothing.
fn (&Conn) close():
    if self.sock != -1:
        os._socket_unguard(self.guard)
        sock_close(self.sock)
        self.sock = -1

fn (&Conn) @deinit():
    self.close()

--| Moves the socket to a new `Conn`, which keeps the timeout, and leaves this one closed. For code that hands a
--| connection on while the value that held it stays where it is, such as the client of an `http_server` after a 101.
fn (&Conn) take() -> Conn:
    sock := self.sock
    timeout := self.timeout
    self.release()
    return Conn{sock: sock, timeout: timeout, guard: if (sock != -1) os._socket_guard(sock) else 0}

--| A connection is sent to another thread (`spawn`) as a new handle to the same socket: the thread that sent it
--| closes its own handle as usual, and the connection stays open until the other thread closes its handle.
fn (&Conn) @send(dst Thread) -> Conn:
    sock := sock_dup(self.sock)
    return Conn{sock: sock, timeout: self.timeout, guard: os._socket_guard_for(dst, sock)}

-- A `Conn` that owns the socket `sock`. Every `Conn`, `Listener` and `UdpSocket` is made by such a function or by `@send`,
-- so that a panic closes the socket.
-fn new_conn(sock Socket) -> Conn:
    return Conn{sock: sock, guard: os._socket_guard(sock)}

-- Gives up the socket without closing it.
-fn (&Conn) release():
    os._socket_unguard(self.guard)
    self.sock = -1

-- Listener.

-fn new_listener(sock Socket) -> Listener:
    return Listener{sock: sock, guard: os._socket_guard(sock)}

-fn new_udp(sock Socket, family int) -> UdpSocket:
    return UdpSocket{sock: sock, family: family, guard: os._socket_guard(sock)}

--| The port that the listener listens on, even when `listen` was given 0. It is 0 for a Unix socket.
fn (&Listener) port() -> int:
    return sock_port(self.sock)

--| Waits for a client and returns its connection, or `error.TimedOut` after the time of `set_timeout`.
fn (&Listener) accept() -> os.Error!Conn:
    if self.sock == -1:
        return error.InvalidArgument
    return new_conn(sock_accept(&self.sock, self.timeout)!)

--| Limits the time that each `accept` waits for a client. `none` (the start) waits as long as it takes.
fn (&Listener) set_timeout(timeout ?time.Duration) -> os.Error!void:
    if self.sock == -1:
        return error.InvalidArgument
    if timeout |t|:
        if t.is_negative():
            return error.InvalidArgument
    self.timeout = timeout

--| Closes the listener. Closing it again does nothing. The file of `listen_unix` stays: remove it with
--| `os.remove_file`.
fn (&Listener) close():
    if self.sock != -1:
        os._socket_unguard(self.guard)
        sock_close(self.sock)
        self.sock = -1

fn (&Listener) @deinit():
    self.close()

--| A listener is sent to another thread (`spawn`) as a new handle to the same socket, as a `Conn` is.
fn (&Listener) @send(dst Thread) -> Listener:
    sock := sock_dup(self.sock)
    return Listener{sock: sock, timeout: self.timeout, guard: os._socket_guard_for(dst, sock)}

-- An address from `getaddrinfo`, copied out of its list.
-type Addr:
    family int
    bytes  []byte

-- The address as text, by `inet_ntop`, without a zone: `parse_ip` reads it.
fn (&Addr) text() -> str:
    buf := [64]byte(0)
    -- The address is at offset 4 in a `sockaddr_in` and at offset 8 in a `sockaddr_in6`, on every platform.
    at := if (self.family == int(AF_INET)) 4 else 8
    #if meta.system() == .windows:
        _ = ws.inet_ntop(i32(self.family), as *self.bytes[at], *buf[0], 64)
    #else:
        _ = lc.inet_ntop(lc.c_int(self.family), as *self.bytes[at], *buf[0], 64)
    return c.from_strz(*buf[0])

-- The address as a host to send to: a link-local IPv6 address (`fe80::/10`) means something only on one interface, so it
-- has its zone. Without it, nothing can be sent back to the address.
fn (&Addr) host() -> str:
    text := self.text()
    if self.family == int(AF_INET) or self.bytes.len() < 28:
        return text
    if self.bytes[8] != 0xfe or (self.bytes[9] && 0xc0) != 0x80:
        return text
    -- The scope id is at offset 24, in the byte order of the machine.
    index := (as[Ptr[r32]] *self.bytes[24]).*
    if index == 0:
        return text
    return text + '%' + zone_name(index)

-- The zone of the interface `index`: its name, or its number on Windows, where the names are long and `getaddrinfo`
-- reads the number.
-fn zone_name(index r32) -> str:
    #if meta.system() == .macos or meta.system() == .linux:
        -- `IF_NAMESIZE` is 16.
        buf := [16]byte(0)
        if lc.if_indextoname(index, *buf[0]) != none:
            return c.from_strz(*buf[0])
    return str(int(index))

-- The most connections that wait for `accept`. The system lowers it to its own limit (`kern.ipc.somaxconn` on macOS,
-- `net.core.somaxconn` on Linux), as with the backlog of Go.
-const Backlog = 4096

-- `AF_INET` on every platform.
const AF_INET = 2

-- The addresses of `host` for a stream socket on `port`. `passive` is for `bind`.
-fn lookup(host str, port int, passive bool) -> os.Error![]Addr:
    return lookup(host, port, passive, false)

-- `dgram` is for a UDP socket. In a fiber only the fiber waits for a name: `getaddrinfo` cannot be polled, so it
-- runs on a thread of the worker pool (`docs/decisions/project_io_blocking_model.md` 규칙 4). An address is looked
-- up on the thread of the fiber, because that does not wait.
-fn lookup(host str, port int, passive bool, dgram bool) -> os.Error![]Addr:
    if time._in_fiber() and is_name(host):
        return (spawn look_up(host, port, passive, dgram)).await()
    return look_up(host, port, passive, dgram)

-- Whether `host` is a name and not an address.
-fn is_name(host str) -> bool:
    -- `parse_ip` takes no zone (`fe80::1%en0`), which only an IPv6 address has.
    end := if (host.contains(':')) host.index('%') ?else host.len() else host.len()
    _ = parse_ip(host[..end]) !else:
        return true
    return false

-fn look_up(host str, port int, passive bool, dgram bool) -> os.Error![]Addr:
    -- An empty name is this computer on macOS and nothing on Linux. A NUL would cut the name short.
    if host.len() == 0 or host.contains('\x00'):
        return error.InvalidArgument
    #if meta.system() == .windows:
        win_startup()!
        chost := str.initz(host)
        cport := str.initz(str(port))
        hints := ws.ADDRINFOA{flags: if (passive) ws.AI_PASSIVE else 0, family: ws.AF_UNSPEC, socktype: if (dgram) ws.SOCK_DGRAM else ws.SOCK_STREAM,
            protocol: 0, addrlen: 0, canonname: none, addr: none, next: none}
        var list Ptr[ws.ADDRINFOA] = none
        c.blocking_begin()
        rc := ws.getaddrinfo(chost.ptr, cport.ptr, &hints, &list)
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
            res += Addr{family: int(info.family), bytes: bytes}
            cur = info.next
        ws.freeaddrinfo(list)
        return res
    #else meta.system() == .macos or meta.system() == .linux:
        chost := str.initz(host)
        cport := str.initz(str(port))
        hints := lc.addrinfo{flags: if (passive) lc.AI_PASSIVE else 0, family: lc.AF_UNSPEC, socktype: if (dgram) lc.SOCK_DGRAM else lc.SOCK_STREAM,
            protocol: 0, addrlen: 0, canonname: none, addr: none, next: none}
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
            res += Addr{family: int(info.family), bytes: bytes}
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
        -- Held by a `Conn` while the fiber waits: a canceled fiber runs only destructors, which close it.
        held := new_conn(as[int] s)
        var on r32 = 1
        _ = ws.ioctlsocket(s, ws.FIONBIO, &on)
        if ws.connect(s, as *a.bytes[0], i32(a.bytes.len())) != 0:
            code := ws.WSAGetLastError()
            if DWORD(code) != win32.WSAEWOULDBLOCK:
                return os.from_win32_error(int(code))
            win_wait(s, ws.POLLWRNORM, timeout)!
            var so_err i32 = 0
            var len i32 = 4
            if ws.getsockopt(s, ws.SOL_SOCKET, ws.SO_ERROR, as *so_err, &len) != 0:
                return os.from_win32_error(int(ws.WSAGetLastError()))
            if so_err != 0:
                return os.from_win32_error(int(so_err))
        held.release()
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(a.family)!
        -- Held by a `Conn` while the fiber waits: a canceled fiber runs only destructors, which close it.
        held := new_conn(int(fd))
        flags := lc.fcntl(fd, lc.F_GETFL, lc.c_int(0))
        _ = lc.fcntl(fd, lc.F_SETFL, flags || as[lc.c_int] lc.O_NONBLOCK)
        if lc.connect(fd, as *a.bytes[0], lc.socklen_t(a.bytes.len())) != 0:
            #if meta.system() == .macos:
                in_progress := lc.errno() == lc.macos.EINPROGRESS
            #else:
                in_progress := lc.errno() == lc.linux.EINPROGRESS
            if !in_progress:
                return os.last_error()
            wait_ready(fd, lc.POLLOUT, timeout)!
            var so_err lc.c_int = 0
            var len lc.socklen_t = 4
            #if meta.system() == .macos:
                rc := lc.getsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_ERROR, as *so_err, &len)
            #else:
                rc := lc.getsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_ERROR, as *so_err, &len)
            if rc != 0:
                return os.last_error()
            if so_err != 0:
                return os.from_errno(int(so_err))
        held.release()
        return int(fd)
    #else:
        return error.Unsupported

-- A stream socket that a program started by this one does not inherit. On macOS it does not raise `SIGPIPE`; on Linux
-- `sock_send` sees to that.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn new_socket(family int) -> os.Error!lc.c_int:
    return new_socket(family, lc.SOCK_STREAM)

#[cond=meta.system() == .macos or meta.system() == .linux]
-fn new_socket(family int, kind lc.c_int) -> os.Error!lc.c_int:
    fd := lc.socket(lc.c_int(family), kind, 0)
    if fd == -1:
        return os.last_error()
    _ = lc.fcntl(fd, lc.F_SETFD, lc.FD_CLOEXEC)
    #if meta.system() == .macos:
        var on lc.c_int = 1
        _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_NOSIGPIPE, as *on, 4)
    return fd

-- Waits until `fd` is ready for `events`, or `error.TimedOut` after `timeout`.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn wait_ready(fd lc.c_int, events i16, timeout ?time.Duration) -> os.Error!void:
    wait_until(fd, events, deadline(timeout))!

-- The monotonic time at which `timeout` is up.
-fn deadline(timeout ?time.Duration) -> ?time.Duration:
    if timeout |t|:
        -- A time this long is taken as no limit, because the sum could leave the range of `Duration`.
        if t >= time.days(365 * 1000):
            return none
        return time.monotonic() + t
    return none

-- The longest that one wait for a socket lasts, in milliseconds. The VM can stop a thread that waits (at the end of the
-- program, or by `cl_vm_interrupt`), and the thread stops at the checkpoint of the loop around the wait. So a wait is
-- cut into parts this long.
-const wait_part_ms = 100

-- The milliseconds of the next part of a wait that ends at `end`. It is 0 when `end` is past, so a wait with a time of
-- 0 takes what is already there.
-fn wait_part(end ?time.Duration) -> int:
    if end |e|:
        left := e - time.monotonic()
        if left.is_negative():
            return 0
        -- Rounded up.
        if left < time.millis(wait_part_ms):
            return left.millis() + 1
    return wait_part_ms

-- Waits until `fd` is ready for `events`, or `error.TimedOut` at the monotonic time `end`. In a fiber only the
-- fiber waits (`fiber_wait`).
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn wait_until(fd lc.c_int, events i16, end ?time.Duration) -> os.Error!void:
    if time._in_fiber():
        return time._await_socket(int(fd), int(events), end)
    while:
        p := lc.pollfd{fd: fd, events: events, revents: 0}
        c.blocking_begin()
        n := lc.poll(&p, 1, lc.c_int(wait_part(end)))
        c.blocking_end()
        if n > 0:
            return
        if n < 0 and lc.errno() != lc.EINTR:
            return os.last_error()
        if end |e|:
            if time.monotonic() >= e:
                return error.TimedOut

-- Whether `code` is `EAGAIN`: a call with `MSG_DONTWAIT`, or on a non-blocking socket, would wait.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn would_block(code lc.c_int) -> bool:
    #if meta.system() == .macos:
        return code == lc.macos.EAGAIN
    #else:
        return code == lc.linux.EAGAIN

-- Makes `sock` non-blocking, as every socket of `net` is. A call that would wait fails (`EAGAIN`, `WSAEWOULDBLOCK`),
-- and `wait_until` or `win_wait_until` does the wait, in parts between which a thread can be stopped. A blocking socket
-- can wait in the call itself:
-- - macOS `send` waits for room for all of a big buffer even with `MSG_DONTWAIT`.
-- - Windows has no such flag.
-- - Two threads that wake for one client on one listener would leave one of them in `accept`.
-fn nonblocking(sock Socket):
    #if meta.system() == .windows:
        win_nonblocking(ws.SOCKET(sock))
    #else meta.system() == .macos or meta.system() == .linux:
        fd := lc.c_int(sock)
        _ = lc.fcntl(fd, lc.F_SETFL, lc.fcntl(fd, lc.F_GETFL, lc.c_int(0)) || as[lc.c_int] lc.O_NONBLOCK)

-- Makes a Windows socket non-blocking: a call that would wait fails with `WSAEWOULDBLOCK`, and `win_wait_until` does
-- the wait in parts.
#[cond=meta.system() == .windows]
-fn win_nonblocking(s ws.SOCKET):
    var on r32 = 1
    _ = ws.ioctlsocket(s, ws.FIONBIO, &on)

-- Whether the last Windows socket call failed because it would wait.
#[cond=meta.system() == .windows]
-fn win_would_block() -> bool:
    return DWORD(ws.WSAGetLastError()) == win32.WSAEWOULDBLOCK

-fn listen_addr(a &Addr) -> os.Error!Socket:
    #if meta.system() == .windows:
        -- Without `SO_REUSEADDR`, which on Windows lets a second socket bind the port that this one listens on.
        -- Go does the same.
        s := win_socket(a.family)!
        if ws.bind(s, as *a.bytes[0], i32(a.bytes.len())) != 0 or ws.listen(s, ws.SOMAXCONN) != 0:
            code := ws.WSAGetLastError()
            _ = ws.closesocket(s)
            return os.from_win32_error(int(code))
        nonblocking(as[int] s)
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        fd := new_socket(a.family)!
        -- A server that restarts can take its port again at once, while the old connections wait out `TIME_WAIT`.
        var on lc.c_int = 1
        #if meta.system() == .macos:
            _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_REUSEADDR, as *on, 4)
        #else:
            _ = lc.setsockopt(fd, lc.linux.SOL_SOCKET, lc.linux.SO_REUSEADDR, as *on, 4)
        if lc.bind(fd, as *a.bytes[0], lc.socklen_t(a.bytes.len())) != 0 or lc.listen(fd, lc.c_int(Backlog)) != 0:
            err := os.last_error()
            _ = lc.close(fd)
            return err
        nonblocking(int(fd))
        return int(fd)
    #else:
        return error.Unsupported

-- `sock_accept`, `sock_recv` and `sock_send` take the field of the handle, not its value. While a fiber waits, another
-- one can close the handle, and the next socket can get the same number: a call with the old number would take the data
-- of that socket. So they look at the field again after each wait.
-fn check_open(sock &Socket) -> os.Error!void:
    if sock.* == -1:
        return error.InvalidArgument

-fn sock_accept(sock &Socket, timeout ?time.Duration) -> os.Error!Socket:
    end := deadline(timeout)
    #if meta.system() == .windows:
        while:
            s := ws.accept(ws.SOCKET(sock.*), none, none)
            if s != ws.INVALID_SOCKET:
                -- The new socket takes the non-blocking mode of the listener.
                _ = kernel32.SetHandleInformation(as s, kernel32.HANDLE_FLAG_INHERIT, 0)
                return as[int] s
            if !win_would_block():
                return os.from_win32_error(int(ws.WSAGetLastError()))
            win_wait_until(ws.SOCKET(sock.*), ws.POLLRDNORM, end)!
            check_open(sock)!
    #else meta.system() == .macos or meta.system() == .linux:
        while:
            fd := lc.accept(lc.c_int(sock.*), none, none)
            if fd != -1:
                _ = lc.fcntl(fd, lc.F_SETFD, lc.FD_CLOEXEC)
                -- macOS gives the new socket the mode of the listener, Linux does not.
                #if meta.system() == .linux:
                    nonblocking(int(fd))
                #if meta.system() == .macos:
                    var on lc.c_int = 1
                    _ = lc.setsockopt(fd, lc.macos.SOL_SOCKET, lc.macos.SO_NOSIGPIPE, as *on, 4)
                return int(fd)
            code := lc.errno()
            if would_block(code):
                wait_until(lc.c_int(sock.*), lc.POLLIN, end)!
                check_open(sock)!
            else code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-- One `recv` that does not wait: `none` when it would.
-fn sock_try_recv(sock Socket, buf [&]byte) -> os.Error!?int:
    #if meta.system() == .windows:
        len := if (buf.length > 0x7fffffff) 0x7fffffff else buf.length
        n := ws.recv(ws.SOCKET(sock), as buf.base, i32(len), 0)
        if n != ws.SOCKET_ERROR:
            return int(n)
        if win_would_block():
            return none
        return os.from_win32_error(int(ws.WSAGetLastError()))
    #else meta.system() == .macos or meta.system() == .linux:
        while:
            n := lc.recv(lc.c_int(sock), as buf.base, lc.size_t(buf.length), dontwait())
            if n >= 0:
                return int(n)
            code := lc.errno()
            if would_block(code):
                return none
            if code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-fn sock_recv(sock &Socket, buf [&]byte, timeout ?time.Duration) -> os.Error!int:
    #if meta.system() == .windows:
        len := if (buf.length > 0x7fffffff) 0x7fffffff else buf.length
        end := deadline(timeout)
        while:
            n := ws.recv(ws.SOCKET(sock.*), as buf.base, i32(len), 0)
            if n != ws.SOCKET_ERROR:
                return int(n)
            if !win_would_block():
                return os.from_win32_error(int(ws.WSAGetLastError()))
            win_wait_until(ws.SOCKET(sock.*), ws.POLLRDNORM, end)!
            check_open(sock)!
    #else meta.system() == .macos or meta.system() == .linux:
        end := deadline(timeout)
        while:
            n := lc.recv(lc.c_int(sock.*), as buf.base, lc.size_t(buf.length), dontwait())
            if n >= 0:
                return int(n)
            code := lc.errno()
            if would_block(code):
                wait_until(lc.c_int(sock.*), lc.POLLIN, end)!
                check_open(sock)!
            else code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-fn sock_send(sock &Socket, buf [&const]byte, timeout ?time.Duration) -> os.Error!int:
    #if meta.system() == .windows:
        len := if (buf.len() > 0x7fffffff) 0x7fffffff else buf.len()
        end := deadline(timeout)
        while:
            n := ws.send(ws.SOCKET(sock.*), as buf.ptr(), i32(len), 0)
            if n != ws.SOCKET_ERROR:
                return int(n)
            if !win_would_block():
                return os.from_win32_error(int(ws.WSAGetLastError()))
            win_wait_until(ws.SOCKET(sock.*), ws.POLLWRNORM, end)!
            check_open(sock)!
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .linux:
            flags := lc.linux.MSG_NOSIGNAL || dontwait()
        #else:
            flags := dontwait()
        end := deadline(timeout)
        while:
            n := lc.send(lc.c_int(sock.*), as buf.ptr(), lc.size_t(buf.len()), flags)
            if n >= 0:
                return int(n)
            code := lc.errno()
            if would_block(code):
                wait_until(lc.c_int(sock.*), lc.POLLOUT, end)!
                check_open(sock)!
            else code != lc.EINTR:
                return os.last_error()
    #else:
        return error.Unsupported

-- `MSG_DONTWAIT`: a `recv` or a `send` that would wait fails with `EAGAIN`, and `wait_until` does the wait. The sockets
-- are non-blocking too (`nonblocking`), but the flag keeps a call from waiting on a socket that some other code made
-- blocking.
#[cond=meta.system() == .macos or meta.system() == .linux]
-fn dontwait() -> lc.c_int:
    #if meta.system() == .macos:
        return lc.macos.MSG_DONTWAIT
    #else:
        return lc.linux.MSG_DONTWAIT

-- Checks the time of `set_timeout` of a `Conn` or a `UdpSocket`: it must be positive or `none`. The waits count the
-- time themselves (`deadline`), so each handle of a socket that `spawn` moved has its own.
-fn check_timeout(timeout ?time.Duration) -> os.Error!void:
    if timeout |t|:
        if t.is_negative() or t.to_float() == 0:
            return error.InvalidArgument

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
    -- A Unix socket has no port.
    #if meta.system() == .macos:
        family := int(buf[1])
    #else:
        family := int(buf[0]) || (int(buf[1]) << 8)
    if family == 1:
        return 0
    -- The port is at offset 2, big-endian, in a `sockaddr_in` and a `sockaddr_in6` on every platform.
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
        -- The new socket does not keep the mode of the original.
        win_nonblocking(s)
        return as[int] s
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .macos:
            fd := lc.fcntl(lc.c_int(sock), lc.macos.F_DUPFD_CLOEXEC, lc.c_int(0))
        #else:
            fd := lc.fcntl(lc.c_int(sock), lc.linux.F_DUPFD_CLOEXEC, lc.c_int(0))
        return int(fd)
    #else:
        return -1

-fn sock_close_write(sock Socket) -> os.Error!void:
    -- 1 is `SHUT_WR` and `SD_SEND`.
    #if meta.system() == .windows:
        if ws.shutdown(ws.SOCKET(sock), 1) == ws.SOCKET_ERROR:
            return os.from_win32_error(int(ws.WSAGetLastError()))
    #else meta.system() == .macos or meta.system() == .linux:
        if lc.shutdown(lc.c_int(sock), 1) != 0:
            return os.last_error()
    #else:
        return error.Unsupported

-fn sock_close(sock Socket):
    -- A fiber of this thread that waits for the socket goes on, and sees that the handle is closed (`check_open`).
    time._socket_closed(int(sock))
    #if meta.system() == .windows:
        _ = ws.closesocket(ws.SOCKET(sock))
    #else meta.system() == .macos or meta.system() == .linux:
        _ = lc.close(lc.c_int(sock))

-- A stream socket that a program started by this one does not inherit.
#[cond=meta.system() == .windows]
-fn win_socket(family int) -> os.Error!ws.SOCKET:
    return win_socket(family, ws.SOCK_STREAM, ws.IPPROTO_TCP)

#[cond=meta.system() == .windows]
-fn win_socket(family int, kind i32, proto i32) -> os.Error!ws.SOCKET:
    win_startup()!
    s := ws.WSASocketW(i32(family), kind, proto, none, 0,
        ws.WSA_FLAG_OVERLAPPED || ws.WSA_FLAG_NO_HANDLE_INHERIT)
    if s == ws.INVALID_SOCKET:
        return os.from_win32_error(int(ws.WSAGetLastError()))
    return s

-- Starts Winsock before the first socket. Winsock counts its users: each start adds one, and no `WSACleanup` takes it
-- away while the program runs.
#[cond=meta.system() == .windows]
-fn win_startup() -> os.Error!void:
    data := [ws.WSADATA_SIZE]byte(0)
    rc := ws.WSAStartup(0x0202, as *data[0])
    if rc != 0:
        return os.from_win32_error(int(rc))

-- Waits until `s` is ready for `events`, or `error.TimedOut` after `timeout`.
#[cond=meta.system() == .windows]
-fn win_wait(s ws.SOCKET, events i16, timeout ?time.Duration) -> os.Error!void:
    win_wait_until(s, events, deadline(timeout))!

-- Waits until `s` is ready for `events`, or `error.TimedOut` at the monotonic time `end`. It waits in parts, as
-- `wait_until` does.
#[cond=meta.system() == .windows]
-fn win_wait_until(s ws.SOCKET, events i16, end ?time.Duration) -> os.Error!void:
    if time._in_fiber():
        return time._await_socket(int(s), int(events), end)
    while:
        p := ws.WSAPOLLFD{fd: s, events: events, revents: 0, _pad: 0}
        c.blocking_begin()
        n := ws.WSAPoll(&p, 1, i32(wait_part(end)))
        c.blocking_end()
        if n > 0:
            return
        if n < 0:
            return os.from_win32_error(int(ws.WSAGetLastError()))
        if end |e|:
            if time.monotonic() >= e:
                return error.TimedOut
