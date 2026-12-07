use t 'test'
use net
use http
use time

-- Threads that wait on a socket when the program ends are stopped: the waits are cut into parts, and the loop
-- around them stops at its checkpoint. Before, the end of the program waited for them forever.

fn wait_accept(l net.Listener) -> !str:
    _ = l.accept()!
    return 'accepted'

fn wait_read(c net.Conn) -> !int:
    buf := []byte(16, 0)
    return c.read(buf.span())!

fn wait_datagram(s net.UdpSocket) -> !int:
    buf := []byte(16, 0)
    return s.recv_from(buf.span())!.size

-- Writes that fill the buffers of a connection whose other side does not read. Each is bigger than the buffers, as
-- macOS waits in a `send` for room for all of a big buffer on a blocking socket.
fn wait_write(c net.Conn) -> !void:
    chunk := []byte(1024 * 1024, 0)
    while:
        c.write(chunk.span())!

-- A request to a server that takes it and does not answer.
fn wait_http(port int) -> !int:
    return http.get('http://127.0.0.1:%{port}/')!.status

-- A server that takes a client and keeps its connection open without reading it, while it waits for another. A
-- stopped thread does not close its sockets, so the client stays connected after the end of the program too.
fn hold(l net.Listener) -> !void:
    conn := l.accept()!
    _ = l.accept()!
    conn.close()

-- A server thread that holds the next client.
fn holder() -> !int:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    _ = spawn hold(move l)
    return port

l := net.listen('127.0.0.1', 0)!
port := l.port()
accepting := spawn wait_accept(l)
client := net.connect('127.0.0.1', port)!
t.eq('accepted', accepting.await()!)
-- A thread that waits for a client that does not come.
idle := net.listen('127.0.0.1', 0)!
_ = spawn wait_accept(idle)
_ = spawn wait_read(client)
udp := net.udp_bind('127.0.0.1', 0)!
_ = spawn wait_datagram(udp)
writer := net.connect('127.0.0.1', holder()!)!
_ = spawn wait_write(writer)
_ = spawn wait_http(holder()!)
time.sleep(time.millis(200))

-- A time limit still ends the wait.
timed := net.listen('127.0.0.1', 0)!
timed.set_timeout(time.millis(150))!
start := time.monotonic()
t.eq(error.TimedOut, timed.accept().unwrap_error())
t.eq(true, time.monotonic() - start >= time.millis(150))

--cytest: pass
