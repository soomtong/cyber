use t 'test'
use net
use time

-- Two tasks spawned one right after the other both run while the main thread does something else than `await`.
-- The second got no worker of its own when the first one was still queued, and waited until a task ended: here the
-- first one waits for the main thread, which waits for the second, so the read timed out. The pool has 2 workers
-- or more also with 1 or 2 CPUs.
fn answer(l net.Listener, text str) -> !void:
    conn := l.accept()!
    conn.set_timeout(time.seconds(10))!
    conn.write(text)!

first, second := net.listen('127.0.0.1', 0)!, net.listen('127.0.0.1', 0)!
first_port, second_port := first.port(), second.port()
a := spawn answer(move first, 'a')
b := spawn answer(move second, 'b')

conn := net.connect('127.0.0.1', second_port)!
conn.set_timeout(time.seconds(3))!
t.eq('b', str(conn.read_all()!))
conn2 := net.connect('127.0.0.1', first_port)!
conn2.set_timeout(time.seconds(3))!
t.eq('a', str(conn2.read_all()!))
a.await()!
b.await()!

--cytest: pass
