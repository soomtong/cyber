use t 'test'
use meta
use net
use os
use path
use time

-- A Unix socket: listen, connect, both ways, and a server thread that the listener moved to.
fn serve(l net.Listener) -> !str:
    conn := l.accept()!
    buf := []byte(64, 0)
    n := conn.read(buf.span())!
    conn.write('echo ' + str(buf[0..n]))!
    return 'served'

sock := path.join(os.temp_dir(), 'cy-net-%{os.pid()}.sock')
_ = os.remove_file(sock)
l := net.listen_unix(sock)!
t.eq(0, l.port())
t.eq(error.AddressInUse, net.listen_unix(sock).unwrap_error())
done := spawn serve(l)
c := net.connect_unix(sock)!
-- The other side of a Unix socket has no host and no port.
t.eq(':0', '%{c.peer()!.host}:%{c.peer()!.port}')
c.write('hi')!
t.eq('echo hi', str(c.read_all()!))
t.eq('served', done.await()!)
-- The file stays after the listener: the script removes it.
os.remove_file(sock)!
t.eq(error.NotFound, net.connect_unix(sock).unwrap_error())
t.eq(error.NameTooLong, net.connect_unix('/' + 'x'.repeat(200)).unwrap_error())
t.eq(error.InvalidArgument, net.listen_unix('').unwrap_error())
-- A file that is not a socket: nothing listens there.
plain := path.join(os.temp_dir(), 'cy-net-%{os.pid()}.txt')
os.write_file(plain, 'x')!
t.eq(error.ConnectionRefused, net.connect_unix(plain).unwrap_error())
t.eq(error.ConnectionRefused, net.connect_unix(plain, {timeout: time.millis(50)}).unwrap_error())
os.remove_file(plain)!

-- UDP: a datagram each way, the address that sent it, a time limit, and a datagram cut to the buffer.
a := net.udp_bind('127.0.0.1', 0)!
b := net.udp_bind('127.0.0.1', 0)!
t.eq(true, a.port() > 0)
a.send_to('ping', '127.0.0.1', b.port())!
buf := []byte(100, 0)
d := b.recv_from(buf.span())!
t.eq('ping', str(buf[0..d.size]))
t.eq('127.0.0.1', d.host)
t.eq(a.port(), d.port)
b.send_to([]byte{1, 2, 3}, d.host, d.port)!
t.eq(3, a.recv_from(buf.span())!.size)
a.set_timeout(time.millis(20))!
t.eq(error.TimedOut, a.recv_from(buf.span()).unwrap_error())
b.send_to('x'.repeat(50), 'localhost', a.port())!
small := []byte(10, 0)
t.eq(10, a.recv_from(small.span())!.size)
-- An IPv4 socket has no IPv6 address to send to.
t.eq(error.HostNotFound, a.send_to('x', '::1', 9).unwrap_error())
t.eq(error.InvalidArgument, a.send_to('x', '127.0.0.1', 0).unwrap_error())
t.eq(error.InvalidArgument, a.send_to('x'.repeat(70000), '127.0.0.1', b.port()).unwrap_error())
-- The largest datagram over IPv4 goes, also on macOS.
a.send_to('y'.repeat(65507), '127.0.0.1', b.port())!
big := []byte(65535, 0)
t.eq(65507, b.recv_from(big.span())!.size)

-- IPv6, and an IPv4 address from an IPv6 socket as `::ffff:a.b.c.d`.
v6 := net.udp_bind('::1', 0)!
v6.send_to('six', '::1', v6.port())!
d6 := v6.recv_from(buf.span())!
t.eq('::1', d6.host)
t.eq('six', str(buf[0..d6.size]))
any := net.udp_bind('::', 0)!
any.send_to('four', '127.0.0.1', b.port())!
d4 := b.recv_from(buf.span())!
t.eq('four', str(buf[0..d4.size]))
t.eq('127.0.0.1', d4.host)

a.close()
t.eq(error.InvalidArgument, a.send_to('x', '127.0.0.1', 9).unwrap_error())

--cytest: pass

-- The host of a datagram from a link-local address has its zone, so it can be answered. Before, `send_to` to it was
-- `error.Unreachable`. Only macOS has such an address on the loopback interface (`fe80::1%lo0`).
if meta.system() == .macos:
    ll := net.udp_bind('::', 0)!
    peer := net.udp_bind('::', 0)!
    ll.set_timeout(time.seconds(5))!
    peer.set_timeout(time.seconds(5))!
    ll.send_to('hi', 'fe80::1%lo0', peer.port())!
    from := peer.recv_from(buf.span())!
    t.eq('fe80::1%lo0', from.host)
    peer.send_to('back', from.host, from.port)!
    t.eq(4, ll.recv_from(buf.span())!.size)
    -- `resolve` gives addresses that `parse_ip` reads.
    t.eq({'fe80::1'}, net.resolve('fe80::1%lo0')!)
