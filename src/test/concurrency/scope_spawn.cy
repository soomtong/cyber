use test
use time

-- `s.spawn` starts a thread of the scope. The scope waits for it on every way out of the block.

fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

-- Sleeps and returns how long it slept, so that the caller can tell whether the block waited.
fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

fn elapsed_ms(start Duration) -> int:
    return (time.monotonic() - start).millis()

-- The threads run with the body, and `await` takes their results.
fn sum() -> !int:
    res := 0
    scope |s|:
        a := s.spawn(fib, {20})
        b := s.spawn(fib, {21})
        res = a.await() + b.await()
    return res
test.eq(sum()!, 17711)

-- A dropped future: the block still waits for its thread.
fn dropped() -> !int:
    start := time.monotonic()
    scope |s|:
        _ = s.spawn(nap, {60})
    return elapsed_ms(start)
test.eq(dropped()! >= 60, true)

-- `return` leaves the block after the threads ended.
fn early() -> !int:
    start := time.monotonic()
    scope |s|:
        _ = s.spawn(nap, {60})
        return elapsed_ms(start)
    return -1
test.eq(early()! >= 60, true)

-- `break` and `continue` leave the block after the threads ended too.
fn in_loop() -> !int:
    start := time.monotonic()
    for 0..3 |i|:
        scope |s|:
            _ = s.spawn(nap, {20})
            if i == 0:
                continue
            break
    return elapsed_ms(start)
test.eq(in_loop()! >= 40, true)

-- A failing `!` in the body: the scope cancels the thread where it waits, and the block leaves with the error after
-- the thread ended.
fn fails() -> !void:
    return error.Failed

fn body_fails(start Duration) -> !void:
    scope |s|:
        _ = s.spawn(nap, {5000})
        fails()!

start := time.monotonic()
test.eq(body_fails(start).unwrap_error(), error.Failed)
test.eq(elapsed_ms(start) < 2000, true)

-- Threads and fibers in one scope. `active` counts both.
fn mark(log ^ArrayStore[str], name str) -> !void:
    suspend
    log << name

fn mixed() -> !str:
    log := ^ArrayStore[str]{}
    n := 0
    scope |s|:
        s.start(mark, {log, 'fiber'})
        fut := s.spawn(fib, {15})
        test.eq(s.active() >= 1, true)
        n = fut.await()
    return log[0] + ' ' + n.fmt()
test.eq(mixed()!, 'fiber 610')

-- A `NoCopy` result stays with the future: the join does not take it.
fn build(n int) -> Map[str, int]:
    m := Map[str, int]{}
    for 0..n |i|:
        m['k' + i.fmt()] = i
    return m

fn keep_result() -> !int:
    s := Scope.new()
    fut := s.spawn(build, {3})
    s.join()!
    m := fut.await()
    return m.size()
test.eq(keep_result()!, 3)

-- A `Scope` value: `join` waits for its threads, and so does `@deinit` without a `join`.
fn with_value() -> !int:
    start := time.monotonic()
    s := Scope.new()
    a := s.spawn(nap, {30})
    s.join()!
    test.eq(s.active(), 0)
    return a.await()
test.eq(with_value()!, 30)

fn holds_scope():
    s := Scope.new()
    _ = s.spawn(nap, {40})

fn deinit_joins() -> int:
    start := time.monotonic()
    holds_scope()
    return elapsed_ms(start)
test.eq(deinit_joins() >= 40, true)

-- A scope inside a spawned thread.
fn inner_scope(n int) -> int:
    res := 0
    try:
        scope |s|:
            a := s.spawn(fib, {n})
            b := s.spawn(fib, {n + 1})
            res = a.await() + b.await()
    else:
        res = -1
    return res
test.eq(spawn inner_scope(10).await(), 144)

-- More threads than workers, and each waits for a scope of its own. A scope that waits leaves its place
-- to another worker, so the threads that wait can not hold every worker.
fn fan() -> !int:
    total := 0
    scope |s|:
        futs := Array[Future[int]]{}
        for 0..32 |i|:
            futs.append(s.spawn(inner_scope, {i % 8}))
        for 0..futs.len() |i|:
            total += futs[i].await()
    return total
test.eq(fan()!, 4 * (1 + 2 + 3 + 5 + 8 + 13 + 21 + 34))

-- A scope inside a fiber of a scope that waits for its thread: the fiber gives control back while it waits, and the
-- other fiber runs.
fn waits_in_fiber(out ^int) -> !void:
    scope |s|:
        fut := s.spawn(nap, {30})
        out.* = fut.await()

fn spins(turns ^int, out ^int):
    while out.* == 0:
        turns.* += 1
        suspend

fn nested() -> !int:
    out := ^0
    turns := ^0
    scope |s|:
        s.start(waits_in_fiber, {out})
        s.start(spins, {turns, out})
    return out.*
test.eq(nested()!, 30)

-- The same with a dropped future: the fiber waits in the scope's join.
fn joins_in_fiber(done ^bool) -> !void:
    scope |s|:
        _ = s.spawn(nap, {30})
    done.* = true

fn spins_until(turns ^int, done ^bool):
    while !done.*:
        turns.* += 1
        suspend

fn nested_join() -> !bool:
    done := ^false
    turns := ^0
    scope |s|:
        s.start(joins_in_fiber, {done})
        s.start(spins_until, {turns, done})
    return done.*
test.eq(nested_join()!, true)

-- A loop that resumes a fiber when `waiting()` says it can go on, without `Fiber.wait_ready`: the end of a thread
-- that the fiber's scope waits for lets it go on.
fn hold_scope(done ^bool):
    try:
        scope |s|:
            _ = s.spawn(nap, {30})
    else:
        pass
    done.* = true

done := ^false
w := fiber hold_scope(done)
while w.status() != .done:
    if !w.waiting():
        _ = w.resume()
test.eq(done.*, true)

--cytest: pass
