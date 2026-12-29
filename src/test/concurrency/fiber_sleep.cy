use t 'test'
use time

-- `time.sleep` in a fiber suspends only the fiber: the other fibers of the scope run while it sleeps.
fn slow(log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(30))
    log << 'slow'

fn quick(log ^ArrayStore[str]) -> !void:
    log << 'quick 1'
    time.sleep(time.millis(5))
    log << 'quick 2'

fn joined(log ^ArrayStore[str], sep str) -> str:
    out := ''
    for 0..log.len() |i|:
        if i > 0:
            out += sep
        out += log[i]
    return out

log := ^ArrayStore[str]{}
scope |s|:
    s.start(slow, {log})
    s.start(quick, {log})
t.eq(joined(log, ', '), 'quick 1, quick 2, slow')

-- The fibers wake in the order of their times.
fn nap(ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))
    log << '%{ms}'

log = ^ArrayStore[str]{}
scope |s|:
    s.start(nap, {60, log})
    s.start(nap, {20, log})
    s.start(nap, {40, log})
    s.start(nap, {0, log})
t.eq(joined(log, ' '), '0 20 40 60')

-- A fiber that is cancelled while it sleeps ends there.
type Res:
    id int
    log ^ArrayStore[str]

fn (&Res) @deinit():
    self.log << 'closed %{self.id}'

fn sleeper(log ^ArrayStore[str]) -> !void:
    r := Res{id: 1, log: log}
    time.sleep(time.seconds(30))
    log << 'never'

fn fail() -> !void:
    time.sleep(time.millis(5))
    return error.Boom

log = ^ArrayStore[str]{}
start := time.monotonic()
try:
    scope |s|:
        s.start(sleeper, {log})
        s.start(fail, {})
    t.fail()
else |err|:
    t.eq(err, error.Boom)
t.eq(joined(log, ' '), 'closed 1')
t.eq(time.monotonic() - start < time.seconds(20), true)

-- A scope in a fiber. The times of the two scopes are far apart: the inner scope runs its own fibers first, so a thread
-- that wakes late, with both of them due, logs the inner one first.
fn inner(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.start(nap, {200, log})
        s.start(nap, {5, log})

log = ^ArrayStore[str]{}
scope |s|:
    s.start(inner, {log})
    s.start(nap, {10, log})
t.eq(joined(log, ' '), '5 10 200')

-- Many fibers.
fn count(n ^int) -> !void:
    time.sleep(time.millis(10))
    n.* += 1

n := ^0
scope |s|:
    for 0..200:
        s.start(count, {n})
t.eq(n.*, 200)

-- `time.after` outside a fiber: the thread sleeps until then.
start = time.monotonic()
time.after(time.millis(20)).await()
t.eq(time.monotonic() - start >= time.millis(20), true)

-- `Future.wait_any` with timers.
t.eq(Future.wait_any({time.after(time.millis(300)), time.after(time.millis(1))}), 1)

-- A zero or negative sleep returns at once, and a timer that is dropped is forgotten.
time.sleep(time.nanos(0))
time.sleep(time.millis(-5))
_ = time.after(time.seconds(100))
-- A negative duration past the range of nanoseconds is due at once too.
time.after(time.seconds(-9223372036) + time.seconds(-9223372036)).await()

-- A loop that resumes a fiber without `Fiber.wait_ready` sees its timer.
fn steps(log ^ArrayStore[str]):
    log << '1'
    suspend
    time.sleep(time.millis(10))
    log << '2'

log = ^ArrayStore[str]{}
f := fiber steps(log)
while f.resume() != .done:
    pass
t.eq(joined(log, ' '), '1 2')

-- `waiting` sees it too.
fn nap_only():
    time.sleep(time.millis(10))
g := fiber nap_only()
_ = g.resume()
while g.waiting():
    time.sleep(time.millis(5))
t.eq(g.resume(), .done)

-- A fiber that sleeps completes a future that another fiber waits for: the wait sleeps until the timer instead
-- of handing the future to the host.
fn waiter(fut Future[int], out ^int) -> !void:
    out.* = fut.await()

fn producer(r ^FutureResolver[int]) -> !void:
    time.sleep(time.millis(10))
    r.complete(7)

r := ^FutureResolver.new(int)
out := ^0
scope |s|:
    s.start(waiter, {r.future(), out})
    s.start(producer, {r})
t.eq(out.*, 7)

-- A future of the script that is never completed, and a timer: the timer is first.
r2 := FutureResolver.new(void)
t.eq(Future.wait_any({r2.future(), time.after(time.millis(10))}), 1)

--cytest: pass
