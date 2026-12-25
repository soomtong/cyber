use t 'test'
use net
use time

-- A thread that waits for one spawned thread does not run another one from the queue itself: here a server, which waits
-- for the connection that the waiting thread makes after the wait. Whether a worker took the server first is chance, so
-- each wait is done many times. A wait that runs the server never ends without the time limit of `accept`.

const Rounds = 15

fn serve(l net.Listener) -> !int:
    l.set_timeout(time.seconds(20))!
    _ = l.accept()!
    return 7

fn quick(n int) -> int:
    return n

fn quick_result() -> !int:
    return 1

type Server:
    port int
    task Future[!int]

fn start() -> !Server:
    l := net.listen('127.0.0.1', 0)!
    port := l.port()
    return Server{port: port, task: spawn serve(move l)}

fn finish(srv Server) -> !void:
    conn := net.connect('127.0.0.1', srv.port)!
    t.eq(7, srv.task.await()!)
    conn.close()

-- `await` on the main thread.
for 0..Rounds |i|:
    first := spawn quick(i)
    srv := start()!
    t.eq(i, first.await())
    finish(srv)!

-- `await` in a spawned thread.
fn nested() -> !int:
    for 0..Rounds |i|:
        first := spawn quick(i)
        srv := start()!
        t.eq(i, first.await())
        finish(srv)!
    return Rounds
t.eq(Rounds, (spawn nested()).await()!)

-- `Future.wait_any`, also of a list that holds the server itself.
for 0..Rounds |i|:
    first := spawn quick(i)
    srv := start()!
    t.eq(0, Future.wait_any({first}))
    finish(srv)!
for 0..Rounds |i|:
    srv := start()!
    first := spawn quick_result()
    t.eq(1, Future.wait_any({srv.task, first}))
    finish(srv)!

-- A fiber that awaits, with `Fiber.wait_ready`, and in a scope.
fn wait_quick(f Future[int]):
    _ = f.await()
for 0..Rounds |i|:
    f := fiber wait_quick(spawn quick(i))
    srv := start()!
    _ = f.resume()
    while f.status() != .done:
        _ = Fiber.wait_ready()
        _ = f.resume()
    finish(srv)!
for 0..Rounds |i|:
    first := spawn quick(i)
    srv := start()!
    scope |s|:
        s.start(wait_quick, {first})
    finish(srv)!

-- More threads that wait than the pool can have workers, each for two threads that are behind all of them in the queue:
-- when no worker is left for the queue, the threads that wait run it.
fn wait_two(n int) -> int:
    a := spawn quick(n)
    b := spawn quick(n)
    _ = Future.wait_any({a, b})
    return a.await() + b.await()
var many []Future[int] = {}
for 0..600:
    many += spawn wait_two(1)
sum := 0
for many |f|:
    sum += f.await()
t.eq(1200, sum)

--cytest: pass
