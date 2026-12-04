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

-- read() is 0 once the other side has closed, and read_all() reads up to then.
peer.write('bye')!
peer.close()
peer.close()
t.eq('bye', str(client.read_all()!))
t.eq(0, client.read(buf.span())!)
t.eq(error.InvalidArgument, peer.read(buf.span()).unwrap_error())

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
t.eq(error.ConnectionRefused, net.connect('127.0.0.1', closed_port, {timeout=time.seconds(3000000)}).unwrap_error())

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

--cytest: pass
