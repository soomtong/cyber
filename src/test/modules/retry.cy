use t 'test'
use retry
use time

type Fail error:
    case Flaky
    case Fatal

-- The waits of a policy, before jitter.
exp := retry.exponential(time.millis(10)).cap(time.millis(35))
t.eq(exp.delay(1), time.millis(10))
t.eq(exp.delay(2), time.millis(20))
t.eq(exp.delay(3), time.millis(35))
t.eq(exp.delay(60), time.millis(35))
t.eq(retry.exponential(time.millis(10), 3.0).delay(3), time.millis(90))
t.eq(retry.spaced(time.millis(7)).delay(5), time.millis(7))
t.eq(retry.fixed(time.millis(7)).delay(5), time.millis(7))
-- A wait that grows without a cap stays at the longest wait instead of passing the range of `int`.
t.eq(retry.exponential(time.seconds(1)).delay(200).secs() > 90 * 365 * 86400, true)
t.eq(retry.spaced(time.nanos(0)).delay(3), time.nanos(0))

-- `run` returns the first value, and the last error when the policy gives up.
tries := ^0
v := retry.run(exp.times(5), |_|):
    tries.* += 1
    if tries.* < 3:
        return error.Flaky
    return tries.* * 10
-- A block lambda that returns `error.X` is an open `!int`.
t.eq(type.name(type.of(v)), '!int')
t.eq(v!, 30)
t.eq(tries.*, 3)

tries.* = 0
w := retry.run(retry.spaced(time.millis(1)).times(2), |_|):
    tries.* += 1
    if tries.* > 100:
        return 'never'
    return error.Flaky
t.eq(w !else 'gave up', 'gave up')
t.eq(tries.*, 3)

-- `times(0)` tries once.
tries.* = 0
z := retry.run(retry.spaced(time.millis(1)).times(0), |_|):
    tries.* += 1
    if tries.* > 100:
        return 1
    return error.Flaky
t.eq(z !else -1, -1)
t.eq(tries.*, 1)

-- A function that returns an error set.
fn connect(n &int) -> Fail!str:
    n.* += 1
    if n.* < 2:
        return error.Flaky
    return 'up'

-- The lambda keeps a copy of `count`. A borrow made before it shares the local.
count := 0
c := &count
up := retry.run(retry.spaced(time.millis(1)), |_| connect(c))
-- The result keeps the error set of the function.
t.eq(type.name(type.of(up)), 'Fail!str')
t.eq(up!, 'up')
t.eq(count, 2)

-- `run_if` returns an error that `when` does not accept at once. `when` takes the error set of the function.
fn flaky_then_fatal(n ^int) -> Fail!int:
    n.* += 1
    if n.* == 2:
        return error.Fatal
    if n.* > 100:
        return 0
    return error.Flaky

tries.* = 0
x := retry.run_if(retry.spaced(time.millis(1)).times(5), |_| flaky_then_fatal(tries), |err| err == .Flaky)
t.eq(type.name(type.of(x)), 'Fail!int')
try:
    _ = x!
    t.fail()
else |err|:
    t.eq(err, error.Fatal)
t.eq(tries.*, 2)

-- `when` can be the block.
tries.* = 0
x2 := retry.run_if(retry.spaced(time.millis(1)).times(5), |_| flaky_then_fatal(tries), |err|):
    return switch err:
        case .Flaky => true
        case .Fatal => false
t.eq(x2 !else -1, -1)
t.eq(tries.*, 2)

-- A function that does not fail is an open result too.
t.eq(retry.run(retry.spaced(time.millis(1)), |_| 3)!, 3)

-- `repeat` keeps the error set too.
fn tick(n ^int) -> Fail!void:
    n.* += 1
    if n.* == 2:
        return error.Fatal
ticks := ^0
rep := retry.repeat(retry.spaced(time.millis(1)), |_| tick(ticks))
t.eq(type.name(type.of(rep)), 'Fail!void')
t.eq(ticks.*, 2)

-- `repeat` calls the function once, and again after each wait: `times(3)` calls it 4 times.
runs := ^0
retry.repeat(retry.spaced(time.millis(1)).times(3), |_|)!:
    runs.* += 1
t.eq(runs.*, 4)

-- An error stops `repeat`.
runs.* = 0
res := retry.repeat(retry.spaced(time.millis(1)), |_|):
    runs.* += 1
    if runs.* == 3:
        return error.Fatal
try:
    res!
    t.fail()
else |err|:
    t.eq(err, error.Fatal)
t.eq(runs.*, 3)

-- `fixed` counts the waits from the start of each try: the tries start every 20 ms.
runs.* = 0
start := time.monotonic()
retry.repeat(retry.fixed(time.millis(20)).times(2), |_|)!:
    runs.* += 1
    time.sleep(time.millis(5))
took := (time.monotonic() - start).millis()
t.eq(runs.*, 3)
t.eq(took >= 45 and took < 2000, true)

-- `fixed` skips the starts that a long try missed: the next try starts at once, and the one after it is on the beat
-- again. The first try started at 0 and took 25 ms of a 10 ms period: the next starts now, and the one after on the
-- next multiple of 10 ms.
b := retry.fixed(time.millis(10)).start()
time.sleep(time.millis(25))
t.eq(b.next().?, time.nanos(0))
w2 := b.next().?
t.eq(w2 <= time.millis(10), true)

-- `up_to` gives up before a try that would start later than the limit.
b2 := retry.spaced(time.seconds(1)).up_to(time.millis(500)).start()
t.eq(b2.next() == none, true)
t.eq(b2.retries(), 0)
b5 := retry.spaced(time.millis(10)).up_to(time.seconds(10)).start()
t.eq(b5.next().?, time.millis(10))
t.eq(b5.elapsed() < time.seconds(10), true)

-- `times` without waiting.
b3 := retry.spaced(time.seconds(1)).times(2).start()
t.eq(b3.next() != none, true)
t.eq(b3.next() != none, true)
t.eq(b3.next() == none, true)
t.eq(b3.retries(), 2)

-- Long waits are kept exactly. A growing wait stops at about 95 years.
t.eq(retry.spaced(time.days(100000)).delay(1), time.days(100000))
t.eq(retry.spaced(time.days(10)).cap(time.days(100000)).delay(4), time.days(10))
t.eq(retry.exponential(time.millis(100), 1.7).delay(3), time.millis(289))

-- `up_to` ends `run` too: the third wait would start the try after 25 ms.
tries.* = 0
u := retry.run(retry.spaced(time.millis(10)).up_to(time.millis(25)), |_|):
    tries.* += 1
    if tries.* > 100:
        return 1
    return error.Flaky
t.eq(u !else -1, -1)
t.eq(tries.* >= 2 and tries.* <= 3, true)

-- A `NoCopy` value goes through `run`.
type Token:
    with NoCopy
    id int

tok := retry.run(retry.spaced(time.millis(1)), |_|):
    return Token{id: 7}
t.eq(tok!.id, 7)

-- Inside the fibers of a scope the waits suspend only the fiber: two retries run at the same time. `a` tries at
-- 0, 60 and 120 ms, and `b` at 0, 10 and 20 ms (wide apart: a busy machine delays the wake-ups).
fn try_once(name str, n ^int, log ^ArrayStore[str]) -> Fail!int:
    log << '%{name}%{n.*}'
    n.* += 1
    return error.Flaky

fn tries_of(name str, wait_ms int, log ^ArrayStore[str]) -> !void:
    n := ^0
    res := retry.run(retry.spaced(time.millis(wait_ms)).times(2), |_| try_once(name, n, log))
    t.eq(res !else -1, -1)

seq := ^ArrayStore[str]{}
scope |s|:
    s.start(tries_of, {'a', 60, seq})
    s.start(tries_of, {'b', 10, seq})
order := ''
for 0..seq.len() |i|:
    order += seq[i] + ' '
t.eq(order, 'a0 b0 b1 b2 a1 a2 ')

-- `jitter(f)` waits `1 - f` to `1 + f` of the wait, and `cap` is before jitter.
b6 := retry.exponential(time.millis(100)).cap(time.millis(100)).jitter(0.2).start()
for 0..20:
    d := b6.next().?
    t.eq(d >= time.millis(80) and d <= time.millis(120), true)

b4 := retry.spaced(time.millis(100)).jitter(0.5).start()
for 0..50:
    d := b4.next().?
    t.eq(d >= time.millis(50) and d <= time.millis(150), true)

--cytest: pass
