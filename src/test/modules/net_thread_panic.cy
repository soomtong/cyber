use t 'test'
use net
use time

-- A thread that panics closes its sockets, though nothing runs their `@deinit` (N-257). Before, the other side of a
-- connection waited for its time limit, and a port stayed taken until the program ended.

fn conn_panic(c net.Conn):
    panic('conn')

fn listener_panic(l net.Listener):
    panic('listener')

fn udp_panic(s net.UdpSocket):
    panic('udp')

fn in_fiber(c net.Conn) -> !void:
    scope |s|:
        s.start(boom, {})

fn boom() -> !void:
    panic('in a fiber')

-- Accepts on the thread itself, so the socket was made there and not sent.
fn accept_panic(l net.Listener) -> !void:
    c := l.accept()!
    c.write('x')!
    panic('accepted')

-- The thread that sends a connection panics after that: the connection of the other thread stays open.
fn answer_late(c net.Conn) -> !void:
    time.sleep(time.millis(200))
    c.write('late')!

fn send_and_panic(c net.Conn):
    _ = spawn answer_late(move c)
    panic('the sender stops')

fn give_back(c net.Conn) -> net.Conn:
    return move c

type Pair:
    with NoCopy
    a net.Conn
    b net.Conn

fn pair() -> !Pair:
    l := net.listen('127.0.0.1', 0)!
    a := net.connect('127.0.0.1', l.port())!
    a.set_timeout(time.seconds(5))!
    b := l.accept()!
    return {a: move a, b: move b}

-- Runs `f` until it is true, for 5 seconds at most: the thread panics some time after `spawn`.
fn wait_for(f Func[fn() -> bool]) -> bool:
    for 0..500:
        if f():
            return true
        time.sleep(time.millis(10))
    return false

fn read_rest(c &net.Conn) -> !str:
    return str(c.read_all()!)

p := pair()!
_ = spawn conn_panic(move p.b)
t.eq(read_rest(&p.a)!, '')

q := pair()!
_ = spawn in_fiber(move q.b)
t.eq(read_rest(&q.a)!, '')

l := net.listen('127.0.0.1', 0)!
a := net.connect('127.0.0.1', l.port())!
a.set_timeout(time.seconds(5))!
_ = spawn accept_panic(move l)
t.eq(read_rest(&a)!, 'x')

r := pair()!
_ = spawn send_and_panic(move r.b)
t.eq(read_rest(&r.a)!, 'late')

-- A connection that a thread returns belongs to this thread.
s := pair()!
back := (spawn give_back(move s.b)).await()
back.write('back')!
back.close()
t.eq(read_rest(&s.a)!, 'back')

-- The port can be bound again.
l2 := net.listen('127.0.0.1', 0)!
port := l2.port()
_ = spawn listener_panic(move l2)
t.eq(wait_for(fn() -> bool:
    _ = net.connect('127.0.0.1', port) !else |err|:
        return err == error.ConnectionRefused
    return false
), true)

u := net.udp_bind('127.0.0.1', 0)!
uport := u.port()
_ = spawn udp_panic(move u)
t.eq(wait_for(fn() -> bool:
    _ = net.udp_bind('127.0.0.1', uport) !else:
        return false
    return true
), true)

--cytest: pass
