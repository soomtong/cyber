use t 'test'
use time

-- Ticks come at once and then every `d`, numbered on the schedule: 0 first, then larger numbers. A machine under load
-- can miss a tick, so the numbers are checked to grow, not to be 0, 1, 2.
fn grows(xs []int) -> bool:
    if xs.len() == 0 or xs[0] != 0:
        return false
    for 1..xs.len() |i|:
        if xs[i] <= xs[i - 1]:
            return false
    return true

t0 := time.monotonic()
var got []int = {}
for time.every(time.millis(20)).take(3) |n|:
    got += n
t.eq(3, got.len())
t.eq(true, grows(got))
t.eq(true, time.monotonic() - t0 >= time.millis(40))

-- The time that the body takes does not push the schedule later.
var worked []int = {}
for time.every(time.millis(50)).take(3) |n|:
    worked += n
    time.sleep(time.millis(10))
t.eq(true, grows(worked))

-- A body that takes longer than `d` drops the ticks it missed: the next one comes at once with a later number.
var late []int = {}
for time.every(time.millis(20)) |n|:
    late += n
    if late.len() == 2:
        time.sleep(time.millis(70))
    if late.len() == 3:
        break
t.eq(true, grows(late))
t.eq(true, late[2] - late[1] >= 3)

-- Inside fibers only the fiber waits, so two tickers run together.
fn ticker(name str, ms int, log ^ArrayStore[str]) -> !void:
    for time.every(time.millis(ms)).take(3) |n|:
        log << '%{name}%{n}'

log := ^ArrayStore[str]{}
t3 := time.monotonic()
scope |s|:
    s.start(ticker, {'a', 30, log})
    s.start(ticker, {'b', 20, log})
t.eq(6, log.len())
t.eq('a0', log[0])
t.eq('b0', log[1])
t.eq(true, time.monotonic() - t3 >= time.millis(60))

-- A ticker that is always late still lets the other fibers run and sees a cancel.
fn spin(count ^int) -> !void:
    for time.every(time.nanos(1)):
        count.* += 1

fn slow(count ^int) -> !void:
    for time.every(time.seconds(5)):
        count.* += 1

spins, slows := ^0, ^0
t4 := time.monotonic()
scope |s|:
    s.cancel_after(time.millis(50))
    s.start(spin, {spins})
    s.start(slow, {slows})
t.eq(true, spins.* > 0)
t.eq(1, slows.*)
t.eq(true, time.monotonic() - t4 < time.seconds(4))

-- A ticker that is cancelled while it sleeps ends there.
fn timed() -> !void:
    scope |s|:
        s.timeout(time.millis(30))
        s.start(slow, {^0})
t.eq(error.TimedOut, timed().unwrap_error())

--cytest: pass
