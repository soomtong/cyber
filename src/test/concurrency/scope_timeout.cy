use retry
use t 'test'
use time

fn joined(log ^ArrayStore[str]) -> str:
    out := ''
    for 0..log.len() |i|:
        out += log[i] + ' '
    return out

fn work(name str, ms int, log ^ArrayStore[str]) -> !void:
    time.sleep(time.millis(ms))
    log << name

fn never(fut Future[int], log ^ArrayStore[str]) -> !void:
    _ = fut.await()
    log << 'never'

fn spin(log ^ArrayStore[str]) -> !void:
    n := 0
    while:
        n += 1
        if n % 100 == 0:
            suspend
    log << 'spin'

-- `timeout`: the fibers that are not done are cancelled, and the scope fails with `error.TimedOut`.
log := ^ArrayStore[str]{}
try:
    scope |s|:
        s.timeout(time.millis(40))
        s.start(work, {'fast', 1, log})
        s.start(work, {'slow', 5000, log})
else |err|:
    t.eq(err, error.TimedOut)
    log << 'timed out'
t.eq(joined(log), 'fast timed out ')

-- A fiber that fails first: its error, not `error.TimedOut`.
fn fails() -> !void:
    return error.Bad
try:
    scope |s|:
        s.timeout(time.millis(40))
        s.start(fails, {})
        s.start(work, {'slow', 5000, log})
else |err|:
    t.eq(err, error.Bad)

-- The fibers are done before the deadline: no error.
log = ^ArrayStore[str]{}
fn all_done(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.timeout(time.seconds(5))
        s.start(work, {'a', 1, log})
all_done(log)!
t.eq(joined(log), 'a ')

-- `cancel_after`: the same without an error. A `retry.repeat` that does not stop by itself.
fn ticks(log ^ArrayStore[str]) -> !void:
    retry.repeat(retry.spaced(time.millis(5)), |_|)!:
        log << 't'

log = ^ArrayStore[str]{}
scope |s|:
    s.cancel_after(time.millis(60))
    s.start(ticks, {log})
t.assert(log.len() >= 2)

-- A future that is never completed, and a fiber that only suspends.
log = ^ArrayStore[str]{}
r := FutureResolver.new(int)
try:
    scope |s|:
        s.timeout(time.millis(20))
        s.start(never, {r.future(), log})
        s.start(spin, {log})
else |err|:
    log << '%{err}'
t.eq(joined(log), 'error.TimedOut ')

-- A scope in a fiber: the deadline wakes the fiber that waits for its fibers.
fn inner(log ^ArrayStore[str]) -> !void:
    try:
        scope |s|:
            s.timeout(time.millis(20))
            s.start(never, {FutureResolver.new(int).future(), log})
    else |err|:
        log << 'inner %{err}'

log = ^ArrayStore[str]{}
scope |s|:
    s.start(inner, {log})
    s.start(work, {'outer', 1, log})
t.eq(joined(log), 'outer inner error.TimedOut ')

-- The deadline of an outer scope cancels the fibers of a nested one.
fn nested(log ^ArrayStore[str]) -> !void:
    scope |s|:
        s.start(work, {'deep', 5000, log})

log = ^ArrayStore[str]{}
scope |s|:
    s.cancel_after(time.millis(20))
    s.start(nested, {log})
t.eq(log.len(), 0)

-- A later call replaces the deadline, and a scope after its deadline has none.
log = ^ArrayStore[str]{}
s := Scope.new()
s.timeout(time.millis(10))
s.cancel_after(time.millis(20))
s.start(never, {r.future(), log})
s.join()!
s.start(work, {'later', 30, log})
s.join()!
t.eq(joined(log), 'later ')

-- A deadline that is never due does not keep the scope.
scope |s|:
    s.timeout(time.seconds(10_000_000_000))
    s.start(work, {'x', 1, log})
scope |s|:
    s.cancel_after(time.nanos(0))
    s.start(work, {'y', 1000, log})
t.eq(joined(log), 'later x ')

-- A fiber that runs past the deadline without a `suspend` and is done then: nothing is cancelled, no error.
fn busy() -> !void:
    start := time.monotonic()
    while time.monotonic() - start < time.millis(30):
        pass

scope |s|:
    s.timeout(time.millis(10))
    s.start(busy, {})
-- A scope without fibers.
scope |s|:
    s.timeout(time.nanos(0))

-- A scope in a fiber that a `Fiber.wait_ready` loop runs: the deadline wakes the loop.
fn in_loop(log ^ArrayStore[str], r Future[int]) -> void:
    try:
        scope |s|:
            s.timeout(time.millis(20))
            s.start(never, {r, log})
            s.start(work, {'long', 5000, log})
    else |err|:
        log << 'loop %{err}'

log = ^ArrayStore[str]{}
f := fiber in_loop(log, r.future())
while f.resume() != .done:
    if !Fiber.wait_ready():
        break
t.eq(joined(log), 'loop error.TimedOut ')

-- The same with a loop that resumes only a fiber that is not `waiting`: the deadline ends the wait.
log = ^ArrayStore[str]{}
g := fiber in_loop(log, r.future())
rounds := 0
while g.status() != .done:
    rounds += 1
    if !g.waiting():
        _ = g.resume()
        continue
    if !Fiber.wait_ready() or rounds > 20:
        break
t.eq(joined(log), 'loop error.TimedOut ')

-- After the deadline of a scope no fiber waits.
try:
    scope |s|:
        s.timeout(time.millis(5))
        s.start(never, {r.future(), log})
else:
    pass
t.eq(Fiber.wait_ready(), false)

--cytest: pass
