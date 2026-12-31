use t 'test'
use net
use time

-- resolve() gives the addresses as text; an address is returned as it is.
t.eq(true, net.resolve('localhost')!.contains('127.0.0.1'))
t.eq_slice([]str{'127.0.0.1'}, net.resolve('127.0.0.1')!)
t.eq(error.HostNotFound, net.resolve('no-such-host.invalid').unwrap_error())

-- A listener on a free port, a connection to it, and both ways.
server := net.listen('127.0.0.1', 0)!
t.eq(true, server.port() > 0)
client := net.connect('127.0.0.1', server.port())!
peer := server.accept()!
client.write('hello\n')!
buf := []byte(100, 0)
n := peer.read(buf.span())!
t.eq('hello\n', str(buf[0..n]))
peer.write([]byte{1, 2, 3})!
t.eq(3, client.read(buf.span())!)
t.eq(0, client.read(buf[0..0])!)

-- peer() is the address of the other side: the port of the client is the one that the server sees.
t.eq('127.0.0.1', peer.peer()!.host)
t.eq(server.port(), client.peer()!.port)
t.eq(peer.peer()!.port != server.port(), true)

-- An IPv4 client of a listener on `::` is told by its IPv4 address. Skipped where `::` takes no IPv4.
try:
    any := net.listen('::', 0)!
    c6 := net.connect('127.0.0.1', any.port())!
    p6 := any.accept()!
    t.eq('127.0.0.1', p6.peer()!.host)
else |err|:
    pass

-- try_read() does not wait: none when nothing has arrived, the bytes that have, and 0 at the end.
t.eq(true, client.try_read(buf.span())! == none)
peer.write('ab')!
time.sleep(time.millis(20))
t.eq(2, client.try_read(buf.span())!.?)
t.eq(error.InvalidArgument, client.try_read(buf[0..0]).unwrap_error())

-- read() is 0 once the other side has closed, and read_all() reads up to then.
peer.write('bye')!
peer.close()
peer.close()
t.eq('bye', str(client.read_all()!))
t.eq(0, client.read(buf.span())!)
t.eq(0, client.try_read(buf.span())!.?)
t.eq(error.InvalidArgument, peer.read(buf.span()).unwrap_error())
t.eq(error.InvalidArgument, peer.try_read(buf.span()).unwrap_error())
t.eq(error.InvalidArgument, peer.peer().unwrap_error())

-- set_timeout() limits a read.
c2 := net.connect('localhost', server.port())!
p2 := server.accept()!
p2.set_timeout(time.millis(50))!
start := time.monotonic()
t.eq(error.TimedOut, p2.read(buf.span()).unwrap_error())
t.eq(true, (time.monotonic() - start).millis() >= 40)
p2.set_timeout(none)!
t.eq(error.InvalidArgument, p2.set_timeout(time.millis(0)).unwrap_error())

-- Errors of connect() and listen().
closed := net.listen('127.0.0.1', 0)!
closed_port := closed.port()
closed.close()
t.eq(error.ConnectionRefused, net.connect('127.0.0.1', closed_port).unwrap_error())
t.eq(error.HostNotFound, net.connect('no-such-host.invalid', 80).unwrap_error())
t.eq(error.InvalidArgument, net.connect('127.0.0.1', 70000).unwrap_error())
t.eq(error.AddressInUse, net.listen('127.0.0.1', server.port()).unwrap_error())
t.eq(error.InvalidArgument, net.resolve('').unwrap_error())
t.eq(error.InvalidArgument, net.connect('a\x00b', 80).unwrap_error())
-- A time limit beyond what `poll` takes in one wait.
t.eq(error.ConnectionRefused, net.connect('127.0.0.1', closed_port, {timeout: time.seconds(3000000)}).unwrap_error())

-- A listener and a connection move to another thread, which gets its own handle to the socket.
fn echo_once(l net.Listener) -> !int:
    conn := l.accept()!
    data := []byte(100, 0)
    got := conn.read(data.span())!
    conn.write('echo: ' + str(data[0..got]))!
    return got
port := server.port()
task := spawn echo_once(move server)
c3 := net.connect('127.0.0.1', port)!
c3.write('hi')!
t.eq('echo: hi', str(c3.read_all()!))
t.eq(2, task.await()!)
-- The thread closed its handle and this one was closed when it was sent: nothing listens any more.
t.eq(error.ConnectionRefused, net.connect('127.0.0.1', port).unwrap_error())

fn reply(conn net.Conn, text str) -> !void:
    conn.write(text)!
l4 := net.listen('127.0.0.1', 0)!
c4 := net.connect('127.0.0.1', l4.port())!
p4 := l4.accept()!
spawn reply(move p4, 'from a thread').await()!
t.eq('from a thread', str(c4.read_all()!))

-- A listener with a time limit.
l5 := net.listen('127.0.0.1', 0)!
l5.set_timeout(time.millis(100))!
t.eq(error.TimedOut, l5.accept().unwrap_error())
t.eq(error.InvalidArgument, l5.set_timeout(time.millis(-1)).unwrap_error())
c5 := net.connect('127.0.0.1', l5.port())!
_ = l5.accept()!
l5.set_timeout(none)!

-- Hosts and ports.
t.eq(net.HostPort{host: 'example.com', port: 43}, net.split_host_port('example.com:43')!)
t.eq(net.HostPort{host: '::1', port: 8080}, net.split_host_port('[::1]:8080')!)
t.eq(net.HostPort{host: '', port: 80}, net.split_host_port(':80')!)
-- A host in brackets may be any host, as in Go; leading zeros are kept out of the number.
t.eq(net.HostPort{host: 'example.com', port: 22}, net.split_host_port('[example.com]:22')!)
t.eq(net.HostPort{host: '', port: 80}, net.split_host_port('[]:80')!)
t.eq(net.HostPort{host: 'h', port: 80}, net.split_host_port('h:0080')!)
t.eq(net.HostPort{host: 'fe80::1%eth0', port: 80}, net.split_host_port('[fe80::1%eth0]:80')!)
for {'', 'example.com', '::1', '::1:80', '[::1]', '[::1]x', 'a]:1', '[::1[]:80', '[a:[b]:80', 'h:', '[::1]:', 'h:+1',
        'h:-1', 'h:65536', 'h:x', 'h:8_0', 'h: 80', '[::1', 'h:000000000000000000000065536'} |bad|:
    t.eq(error.InvalidArgument, net.split_host_port(bad).unwrap_error())
t.eq(net.HostPort{host: 'whois.arin.net', port: 43}, net.split_host_port('whois.arin.net', 43)!)
t.eq(net.HostPort{host: 'rwhois.he.net', port: 4321}, net.split_host_port('rwhois.he.net:4321', 43)!)
t.eq(net.HostPort{host: '2001:db8::1', port: 43}, net.split_host_port('2001:db8::1', 43)!)
t.eq(net.HostPort{host: '::1', port: 43}, net.split_host_port('[::1]', 43)!)
t.eq(error.InvalidArgument, net.split_host_port('h', 70000).unwrap_error())
t.eq(net.HostPort{host: 'fe80::1%eth0', port: 43}, net.split_host_port('fe80::1%eth0', 43)!)
for {'::', '::1', '1::', '2001:db8::1', '1:2:3:4:5:6:7:8', '::ffff:192.0.2.1', '64:ff9b::1.2.3.4'} |ip|:
    t.eq(ip, net.split_host_port(ip, 43)!.host)
-- Text with more than one colon that is no IPv6 address, such as a web address, and an empty text.
for {'http://h:80', 'h:80:', 'a:b:c', 'h::80/x', '', 'fe80::1%', '1:2:3:4:5:6:7:8:9', '1::2::3', 'g::1', '12345::1',
        '::1.2.3', '::1.2.3.256', ':1:2:3:4:5:6:7', '1:2:3:4:5:6:7:'} |bad|:
    t.eq(error.InvalidArgument, net.split_host_port(bad, 43).unwrap_error())

-- A time limit of 0 takes a client that is already waiting.
l6 := net.listen('127.0.0.1', 0)!
c6 := net.connect('127.0.0.1', l6.port())!
l6.set_timeout(time.seconds(0))!
time.sleep(time.millis(50))
_ = l6.accept()!
t.eq(error.TimedOut, l6.accept().unwrap_error())
t.eq('[::1]:8080', net.join_host_port('::1', 8080))
t.eq('example.com:43', str(net.HostPort{host: 'example.com', port: 43}))

-- `close_write` ends one direction: the other side reads to the end and can still answer.
fn count_bytes(l net.Listener) -> !int:
    conn := l.accept()!
    n := conn.read_all()!.len()
    conn.write('got %{n}')!
    return n

fn half_close() -> !void:
    l := net.listen('127.0.0.1', 0)!
    conn := net.connect('127.0.0.1', l.port())!
    n := spawn count_bytes(move l)
    conn.write('hello')!
    conn.close_write()!
    t.eq('got 5', str(conn.read_all()!))
    t.eq(5, n.await()!)
    conn.close()
    t.eq(error.InvalidArgument, conn.close_write().unwrap_error())
half_close()!

--cytest: pass
