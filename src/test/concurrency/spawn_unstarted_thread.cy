use t 'test'
use net
use time

-- A `spawn` whose thread was made but not started frees it when a panic or a stop comes first (N-125). Before, the
-- thread leaked, and the sockets that `@send` made for it stayed open until the program ended.

type Bad:
    with NoCopy
    n int

fn (&Bad) @send(dst Thread) -> Bad:
    panic('bad send')

-- Its `@send` runs until the thread that sends it is stopped.
type Slow:
    with NoCopy
    n int

fn (&Slow) @send(dst Thread) -> Slow:
    n := 0
    while true:
        n += 1
    return Slow{n: n}

fn take(c net.Conn, b Bad) -> int:
    return b.n

fn take_slow(s Slow) -> int:
    return s.n

-- The connection is sent to the new thread first, then the second argument panics.
fn send_then_panic(c net.Conn) -> int:
    f := spawn take(move c, Bad{n: 1})
    return f.await()

fn take_bad(b Bad) -> int:
    return b.n

-- The same through a scope (`s.spawn`). A `net.Conn` cannot be its argument yet (N-258).
fn scope_send_panic() -> !void:
    scope |s|:
        _ = s.spawn(take_bad, {Bad{n: 2}})

fn keep_spawning() -> int:
    n := 0
    while true:
        _ = spawn take_slow(Slow{n: n})
        n += 1
    return n

fn pair() -> !net.Conn:
    l := net.listen('127.0.0.1', 0)!
    a := net.connect('127.0.0.1', l.port())!
    a.set_timeout(time.seconds(5))!
    b := l.accept()!
    _ = spawn send_then_panic(move b)
    return move a

-- The other side reads the end at once: no thread kept the connection.
a := pair()!
t.eq(str(a.read_all()!), '')
switch (spawn scope_send_panic()).outcome():
    case .done: t.eq('done', 'panicked')
    case .panicked |msg|: t.eq('bad send', msg)
    case .cancelled: t.eq('cancelled', 'panicked')

-- The program ends while a thread is in the `@send` of a `spawn`.
_ = spawn keep_spawning()
time.sleep(time.millis(50))

--cytest: pass
