use t 'test'
use net
use time

-- A fiber that waits on a socket suspends only itself: the thread polls the sockets of its fibers and runs the
-- others (`docs/decisions/project_io_blocking_model.md` 규칙 3). Before, `accept` in a fiber blocked the thread, and
-- a client fiber of the same thread never ran.

fn serve(l &net.Listener, n int) -> !void:
    for 0..n |i|:
        conn := l.accept()!
        buf := [64]byte(0)
        k := conn.read(buf[..])!
        conn.write(buf[0..k])!

fn client(port int, msg str, log ^ArrayStore[str]) -> !void:
    conn := net.connect('127.0.0.1', port)!
    time.sleep(time.millis(50))
    conn.write(msg)!
    buf := [64]byte(0)
    k := conn.read(buf[..])!
    log << str(buf[0..k])

-- An echo server and its clients on the fibers of one thread. Each client sleeps 50 ms before it writes, so the
-- whole takes about 50 ms only when the waits overlap.
fn echo(clients int) -> !int:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    log := ^ArrayStore[str]{}
    scope |s|:
        s.start(serve, {&l, clients})
        for 0..clients |i|:
            s.start(client, {port, 'm%{i}', log})
    return log.len()

fn wait_read(conn &net.Conn, out ^ArrayStore[error]) -> !void:
    buf := [8]byte(0)
    _ = conn.read(buf[..]) !else |err|:
        out << err
        return

fn wait_accept(l &net.Listener) -> !void:
    _ = l.accept()!

fn echo_three() -> !void:
    t.eq(3, echo(3)!)

fn close_later(conn &net.Conn) -> !void:
    time.sleep(time.millis(20))
    conn.close()

fn accept_quiet(l &net.Listener) -> !void:
    _ = l.accept() !else:
        return

fn close_when(got ^ArrayStore[int], n int, l &net.Listener) -> !void:
    while got.len() < n:
        time.sleep(time.millis(5))
    l.close()

fn work() -> int:
    return 1

fn awaits(n int, out ^ArrayStore[int]) -> !void:
    for 0..n |i|:
        out << (spawn work()).await()

fn count(n ^ArrayStore[int]) -> !void:
    for 0..1000 |i|:
        n << i
        suspend

-- `echo` on a spawned thread: its fibers wait the same way.
fn echo_spawned() -> !int:
    return echo(3)!

start := time.monotonic()
t.eq(3, echo(3)!)
t.eq(true, time.monotonic() - start < time.millis(500))

-- A time limit in a fiber: `error.TimedOut` after it, and the other fibers ran meanwhile.
l := net.listen('127.0.0.1', 0)!
conn := net.connect('127.0.0.1', l.port())!
conn.set_timeout(time.millis(100))!
ticks := ^ArrayStore[int]{}
errs := ^ArrayStore[error]{}
start = time.monotonic()
scope |s|:
    s.start(wait_read, {&conn, errs})
    s.start(count, {ticks})
t.eq(error.TimedOut, errs[0])
t.eq(1000, ticks.len())
took := time.monotonic() - start
t.eq(true, took >= time.millis(90) and took < time.millis(1000))

-- A fiber that waits on a socket is cancelled with its scope, and its socket leaves the poll.
start = time.monotonic()
scope |s|:
    s.cancel_after(time.millis(50))
    s.start(wait_accept, {&l})
t.eq(true, time.monotonic() - start < time.millis(500))

-- A fiber that never waits for long does not keep the others from their sockets.
start = time.monotonic()
ticks2 := ^ArrayStore[int]{}
scope |s|:
    s.start(count, {ticks2})
    s.start(echo_three, {})
t.eq(1000, ticks2.len())
t.eq(true, time.monotonic() - start < time.millis(500))

-- A socket that another fiber closes ends the wait for it with an error.
conn2 := net.connect('127.0.0.1', l.port())!
errs2 := ^ArrayStore[error]{}
start = time.monotonic()
scope |s|:
    s.start(wait_read, {&conn2, errs2})
    s.start(close_later, {&conn2})
t.eq(1, errs2.len())
t.eq(true, time.monotonic() - start < time.millis(500))

-- A spawned thread that is done ends the poll of the sockets: the fiber that awaits it goes on at once.
got := ^ArrayStore[int]{}
start = time.monotonic()
scope |s|:
    s.cancel_after(time.seconds(5))
    s.start(accept_quiet, {&l})
    s.start(awaits, {50, got})
    s.start(close_when, {got, 50, &l})
t.eq(50, got.len())
t.eq(true, time.monotonic() - start < time.millis(1000))

t.eq(3, (spawn echo_spawned()).await()!)

-- Many connections on one thread. The server takes one at a time, so they stay below the backlog of `listen`
-- (128), past which macOS resets a connection.
t.eq(100, echo(100)!)

-- A socket that closes while a fiber waits on it ends the wait, with the same error on every platform.
fn wait_datagram(sock &net.UdpSocket, got ^ArrayStore[str]) -> !void:
    buf := [8]byte(0)
    got << '%{sock.recv_from(buf[..]).unwrap_error()}'

fn close_soon(sock &net.UdpSocket) -> !void:
    time.sleep(time.millis(30))
    sock.close()

fn closed_wait() -> !void:
    sock := net.udp_bind('127.0.0.1', 0)!
    got := ^ArrayStore[str]{}
    scope |s|:
        s.start(wait_datagram, {&sock, got})
        s.start(close_soon, {&sock})
    t.eq('error.InvalidArgument', got[0])
closed_wait()!

-- The next connection can get the number of a socket that was closed. A fiber that waited for the closed one does not
-- take its data (N-268).
fn read_into(c ^net.Conn, out ^ArrayStore[str]) -> !void:
    buf := [64]byte(0)
    n := c.read(buf[..]) !else |err|:
        out << '%{err}'
        return
    out << str(buf[0..n])

fn swap_conn(l ^net.Listener, x ^net.Conn, x_client ^net.Conn, y_client ^net.Conn, ready bool, out ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(30))
    if ready:
        -- The socket is ready before it closes, so the wait can be over while its fiber has not run yet.
        x_client.write('for X')!
    x.close()
    y := ^(l.accept()!)
    y_client.write('for Y')!
    -- Lets the reader of X run while the data of Y waits.
    time.sleep(time.millis(30))
    y.set_timeout(time.seconds(5))!
    read_into(y, out)!

fn reuse(ready bool) -> !void:
    l := ^(net.listen('127.0.0.1', 0)!)
    x_client := ^(net.connect('127.0.0.1', l.port())!)
    x := ^(l.accept()!)
    y_client := ^(net.connect('127.0.0.1', l.port())!)
    of_x := ^ArrayStore[str]{}
    of_y := ^ArrayStore[str]{}
    scope |s|:
        s.start(read_into, {x, of_x})
        s.start(swap_conn, {l, x, x_client, y_client, ready, of_y})
    t.eq('error.InvalidArgument', of_x[0])
    t.eq('for Y', of_y[0])
reuse(false)!
reuse(true)!

-- The same for a listener.
fn accept_into(l ^net.Listener, out ^ArrayStore[str]) -> !void:
    _ = l.accept() !else |err|:
        out << '%{err}'
        return
    out << 'accepted'

fn swap_listener(l ^net.Listener, out ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(30))
    l.close()
    l2 := ^(net.listen('127.0.0.1', 0)!)
    l2.set_timeout(time.seconds(5))!
    c := net.connect('127.0.0.1', l2.port())!
    -- Lets the old `accept` run while the client waits.
    time.sleep(time.millis(30))
    accept_into(l2, out)!

fn reuse_listener() -> !void:
    l := ^(net.listen('127.0.0.1', 0)!)
    old := ^ArrayStore[str]{}
    new := ^ArrayStore[str]{}
    scope |s|:
        s.start(accept_into, {l, old})
        s.start(swap_listener, {l, new})
    t.eq('error.InvalidArgument', old[0])
    t.eq('accepted', new[0])
reuse_listener()!

--cytest: pass
