use t 'test'
use time

-- Fibers that sleep in a spawned thread: the thread has its own timers.
fn count(n ^int) -> !void:
    time.sleep(time.millis(10))
    n.* += 1

fn in_thread() -> int:
    m := ^0
    try:
        scope |s|:
            for 0..20:
                s.start(count, {m})
    else:
        return -1
    return m.*

a := spawn in_thread()
b := spawn in_thread()
t.eq(a.await() + b.await(), 40)

--cytest: pass
