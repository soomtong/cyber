use t 'test'
use time

-- A spawned task that waits in a blocking call (a sleep, a socket) leaves its place for the CPU to another: the pool
-- starts more workers than CPUs for them, so 160 tasks of 300 ms take about 300 ms, not 300 ms for each CPU.
fn nap(i int) -> int:
    time.sleep(time.millis(300))
    return i

start := time.monotonic()
var tasks []Future[int] = {}
for 0..160 |i|:
    tasks += spawn nap(i)
total := 0
for tasks |task|:
    total += task.await()
took := time.monotonic() - start
t.eq(12720, total)
t.eq(true, took < time.millis(1500))

--cytest: pass
