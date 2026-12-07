use t 'test'
use net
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
time.sleep(time.millis(50))

-- A time limit still ends the wait.
timed := net.listen('127.0.0.1', 0)!
timed.set_timeout(time.millis(150))!
start := time.monotonic()
t.eq(error.TimedOut, timed.accept().unwrap_error())
t.eq(true, time.monotonic() - start >= time.millis(150))

--cytest: pass
