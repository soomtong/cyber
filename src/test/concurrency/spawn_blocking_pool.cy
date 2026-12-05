use t 'test'
use net
use time

-- A spawned task that waits in a blocking call (a socket, a sleep) leaves its place for the CPU to another: the pool
-- starts more workers than CPUs for them. Here 40 tasks each connect and wait for a byte, and the main thread writes
-- the bytes only after it has accepted all 40 connections, so the 40 tasks must wait at the same time. With workers
-- only for the CPUs, the tasks after the first few never ran and an `accept` timed out.
-- The test does not measure time: a slow machine only makes it slower (an earlier bound of 4 s for 160 sleeps was
-- missed by a debug build on a busy 3-CPU runner).
const Tasks = 40

fn wait_byte(port int) -> !str:
    conn := net.connect('127.0.0.1', port)!
    conn.set_timeout(time.seconds(30))!
    return str(conn.read_all()!)

l := net.listen('127.0.0.1', 0)!
l.set_timeout(time.seconds(30))!
port := l.port()
var tasks []Future[!str] = {}
for 0..Tasks:
    tasks += spawn wait_byte(port)
conns := Array[net.Conn]{}
for 0..Tasks:
    conns << l.accept()!
for conns |&conn|:
    conn.write('x')!
    conn.close()
n := 0
for tasks |task|:
    t.eq('x', task.await()!)
    n += 1
t.eq(Tasks, n)

--cytest: pass
