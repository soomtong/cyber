use t 'test'
use time

fn slow(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

-- A spawned thread that ends in time, and one that does not; the late one can be awaited again.
t.eq(10, time.await_timeout(spawn slow(10), time.seconds(5))!)
-- Right after the spawn, the task may still be queued: the wait leaves it to a worker and keeps the time.
late := spawn slow(200)
t0 := time.monotonic()
t.eq(error.TimedOut, time.await_timeout(late, time.millis(20)).unwrap_error())
t.eq(true, time.monotonic() - t0 < time.millis(150))
t.eq(200, time.await_timeout(late, time.seconds(5))!)
t.eq(200, late.await())

-- A future that is done does not wait, also with no time at all.
t.eq('done', time.await_timeout(Future.complete('done'), time.millis(0))!)

-- A future that nothing completes times out: the timer wakes the wait.
r := FutureResolver.new(int)
start := time.monotonic()
t.eq(error.TimedOut, time.await_timeout(r.future(), time.millis(30)).unwrap_error())
t.eq(true, time.monotonic() - start >= time.millis(30))

-- In a fiber only the fiber waits: the other fiber of the scope runs meanwhile.
fn waits(log ^ArrayStore[str]) -> !void:
    never := FutureResolver.new(str)
    got := time.await_timeout(never.future(), time.millis(30)) !else 'timed out'
    log << got

fn quick(log ^ArrayStore[str]) -> !void:
    log << 'quick'

log := ^ArrayStore[str]{}
scope |s|:
    s.start(waits, {log})
    s.start(quick, {log})
t.eq(2, log.len())
t.eq('quick', log[0])
t.eq('timed out', log[1])

-- await_all keeps the order of the list.
t.eq([]int{30, 10, 5}, Future.await_all([]Future[int]{spawn slow(30), spawn slow(10), Future.complete(5)}))
t.eq(0, Future.await_all([]Future[int]{}).len())


-- A future of a result: the time out and its error in one result, unwrapped with one `!`.
type FetchError error:
    case Missing

fn closed(n int) -> FetchError!int:
    if n < 0:
        return error.Missing
    return n

fn open(n int) -> !int:
    if n < 0:
        return error.Bad
    return n

fn closed_caller(n int) -> (TimeoutError || FetchError)!int:
    return time.await_timeout(spawn closed(n), time.seconds(5))!

t.eq(3, closed_caller(3)!)
name := switch closed_caller(-1).unwrap_error():
    case .TimedOut => 'timed out'
    case .Missing => 'missing'
t.eq('missing', name)
var open_res !int = time.await_timeout(spawn open(2), time.seconds(5))
t.eq(2, open_res!)
t.eq(error.Bad, time.await_timeout(spawn open(-1), time.seconds(5)).unwrap_error())

--cytest: pass
