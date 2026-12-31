-- The `pool` module with a pretend connection: lending, giving back, the queue of fibers, lifetimes and closing.
use pool
use t 'test'
use time

type Fake:
    id int
    dropped bool = false

fn (&Fake) drop_connection():
    self.dropped = true

type Made:
    next int = 1

-- Lends a connection as a client module does: an idle one, or a new one that `made` numbers.
fn borrow(core ^pool.Core[^Fake], made ^Made) -> !^Fake:
    if pool.get(core)! |c|:
        return c
    slot := pool.Slot[^Fake]{core: core}
    c := ^Fake{id: made.next}
    made.next += 1
    slot.kept = true
    return c

-- The newest idle connection is lent first; an unclean one is dropped.
core := ^pool.Core[^Fake]{opts: {size: 2}}
made := ^Made{}
a := borrow(core, made)!
b := borrow(core, made)!
t.eq(2, pool.stats(core).open)
pool.give_back(core, a, time.monotonic(), true)
pool.give_back(core, b, time.monotonic(), true)
t.eq(2, pool.stats(core).idle)
t.eq(2, borrow(core, made)!.id)
c := borrow(core, made)!
t.eq(1, c.id)
pool.give_back(core, c, time.monotonic(), false)
t.eq(true, c.dropped)
t.eq(1, pool.stats(core).open)

-- A connection whose making failed is not counted.
fn failing(core ^pool.Core[^Fake]) -> !void:
    if pool.get(core)! |c|:
        return
    _slot := pool.Slot[^Fake]{core: core}
    return error.Refused

t.eq(error.Refused, failing(core).unwrap_error())
t.eq(1, pool.stats(core).open)

-- Without a fiber, a full pool does not wait.
d := borrow(core, made)!
t.eq(error.Exhausted, borrow(core, made).unwrap_error())

-- Too old and idle too long: dropped instead of lent.
old := ^pool.Core[^Fake]{opts: {size: 2, max_lifetime: time.millis(20), idle_timeout: time.millis(40)}}
e := borrow(old, made)!
born := time.monotonic()
time.sleep(time.millis(30))
pool.give_back(old, e, born, true)
t.eq(true, e.dropped)
t.eq(0, pool.stats(old).open)
f := borrow(old, made)!
pool.give_back(old, f, time.monotonic(), true)
time.sleep(time.millis(50))
g := borrow(old, made)!
t.eq(true, f.dropped)
t.eq(false, g.id == f.id)

-- Fibers wait in the order they came, and one that waits too long is `error.Exhausted`.
fn hold(core ^pool.Core[^Fake], made ^Made, order ^[]int, n int, ms int) -> !void:
    c := borrow(core, made)!
    order.* += n
    time.sleep(time.millis(ms))
    pool.give_back(core, c, time.monotonic(), true)

queue := ^pool.Core[^Fake]{opts: {size: 1, wait: time.millis(200)}}
order := ^[]int{}
scope |s|:
    s.start(hold, {queue, made, order, 1, 30})
    s.start(hold, {queue, made, order, 2, 10})
    s.start(hold, {queue, made, order, 3, 10})
t.eq({1, 2, 3}, order.*)
t.eq(1, pool.stats(queue).open)

fn late(core ^pool.Core[^Fake], made ^Made, got ^[]error) -> !void:
    _ = borrow(core, made) !else |err|:
        got.* += err
        return

short := ^pool.Core[^Fake]{opts: {size: 1, wait: time.millis(20)}}
got := ^[]error{}
scope |s|:
    s.start(hold, {short, made, order, 4, 60})
    s.start(late, {short, made, got})
t.eq({error.Exhausted}, got.*)

-- Closing hands back the idle connections and wakes the fibers that wait with `error.Closed`. A lent connection is
-- dropped when it comes back.
fn close_soon(core ^pool.Core[^Fake]) -> !void:
    time.sleep(time.millis(20))
    t.eq(0, pool.close(core).len())

ending := ^pool.Core[^Fake]{opts: {size: 2}}
h := borrow(ending, made)!
i := borrow(ending, made)!
pool.give_back(ending, h, time.monotonic(), true)
_j := borrow(ending, made)!
got2 := ^[]error{}
scope |s|:
    s.start(late, {ending, made, got2})
    s.start(close_soon, {ending})
t.eq({error.Closed}, got2.*)
pool.give_back(ending, i, time.monotonic(), true)
t.eq(true, i.dropped)
t.eq(error.Closed, borrow(ending, made).unwrap_error())

idle_core := ^pool.Core[^Fake]{opts: {size: 2}}
k := borrow(idle_core, made)!
pool.give_back(idle_core, k, time.monotonic(), true)
idle := pool.close(idle_core)
t.eq(1, idle.len())
t.eq(k.id, idle[0].id)
t.eq(0, pool.stats(idle_core).open)

-- A `Core` sent to another thread is empty there, with the same options.
fn on_thread(core ^pool.Core[^Fake]) -> pool.Stats:
    t.eq(3, core.opts.size)
    return pool.stats(core)

sent := ^pool.Core[^Fake]{opts: {size: 3}}
l1 := borrow(sent, made)!
l2 := borrow(sent, made)!
pool.give_back(sent, l2, time.monotonic(), true)
there := (spawn on_thread(sent)).await()
t.eq(0, there.open)
t.eq(0, there.idle)
t.eq(2, pool.stats(sent).open)
pool.give_back(sent, l1, time.monotonic(), true)

-- `waiting` counts the fibers in the queue.
fn peek(core ^pool.Core[^Fake], seen ^[]int) -> !void:
    time.sleep(time.millis(10))
    seen.* += pool.stats(core).waiting

busy := ^pool.Core[^Fake]{opts: {size: 1, wait: time.millis(40)}}
held := borrow(busy, made)!
seen := ^[]int{}
got3 := ^[]error{}
scope |s|:
    s.start(late, {busy, made, got3})
    s.start(peek, {busy, seen})
t.eq({1}, seen.*)
t.eq(0, pool.stats(busy).waiting)
pool.give_back(busy, held, time.monotonic(), true)

--cytest: pass
