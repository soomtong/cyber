use test
use time

-- `timeout` cancels the fibers and the threads, and the scope waits until the threads ended.

fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

fn work(log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(5000))
    log << 'work'

fn timed(log ^ArrayStore[str]) -> !int:
    start := time.monotonic()
    try:
        scope |s|:
            s.timeout(time.millis(10))
            s.start(work, {log})
            _ = s.spawn(nap, {5000})
    else |err|:
        test.eq(err, error.TimedOut)
        log << 'timed out'
    return (time.monotonic() - start).millis()

log := ^ArrayStore[str]{}
ms := timed(log)!
test.eq(log.len(), 1)
test.eq(log[0], 'timed out')
-- At the deadline: neither the fiber nor the thread ran to its end.
test.eq(ms >= 10, true)
test.eq(ms < 2000, true)

-- A deadline that is over before the thread ends with only the thread left still fails the scope.
fn only_thread() -> !void:
    scope |s|:
        s.timeout(time.millis(10))
        _ = s.spawn(nap, {5000})
test.eq(only_thread().unwrap_error(), error.TimedOut)

--cytest: pass
