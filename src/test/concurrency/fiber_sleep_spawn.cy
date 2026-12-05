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

-- The threads wait at the same time, each with the futures of its own fibers.
a := spawn in_thread()
b := spawn in_thread()
c := spawn in_thread()
d := spawn in_thread()
t.eq(a.await() + b.await() + c.await() + d.await(), 80)

-- In a spawned thread the wait can not go to the host: it sleeps until the timer of the fiber that completes
-- the future.
fn waiter(fut Future[int], out ^int) -> !void:
    out.* = fut.await()

fn producer(r ^FutureResolver[int]) -> !void:
    time.sleep(time.millis(10))
    r.complete(7)

fn produced() -> int:
    r := ^FutureResolver.new(int)
    out := ^0
    try:
        scope |s|:
            s.start(waiter, {r.future(), out})
            s.start(producer, {r})
    else:
        return -1
    return out.*

t.eq(spawn produced().await(), 7)

-- `Future.wait_any` of a future that no one completes and a timer, in a spawned thread.
fn first_due() -> int:
    r := FutureResolver.new(void)
    return Future.wait_any({r.future(), time.after(time.millis(10))})

t.eq(spawn first_due().await(), 1)

--cytest: pass
