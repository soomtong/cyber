use test
use time

-- An error that the entry of a thread returns fails the scope like an error of a fiber.

type FetchError error:
    case BadStatus

fn fetch(url str) -> FetchError!str:
    if url.len() == 0:
        -- After the fiber of `load` had its first turn.
        time.sleep(time.millis(50))
        return error.BadStatus
    return 'body of ' + url

-- Turns until it is cancelled at its `suspend`.
fn poll(log ^ArrayStore[str]):
    while:
        log << 'tick'
        suspend

-- The error set of the block has the error set of the thread's entry. The fiber is cancelled.
fn load(log ^ArrayStore[str]) -> FetchError!void:
    scope |s|:
        s.start(poll, {log})
        _ = s.spawn(fetch, {''})
    log << 'not reached'

fn check_load():
    log := ^ArrayStore[str]{}
    load(log) !else |err|:
        test.eq(err, error.BadStatus)
        test.eq(log.len() > 0, true)
        test.eq(log[log.len() - 1], 'tick')
        return
    test.fail()
check_load()

-- `await` of the future gives the same result.
fn awaits() -> !str:
    res := ''
    try:
        scope |s|:
            fut := s.spawn(fetch, {''})
            try:
                _ = fut.await()!
            else |err|:
                res = 'await: ' + err.sym().name()
    else |err|:
        res += ', block: ' + err.sym().name()
    return res
test.eq(awaits()!, 'await: BadStatus, block: BadStatus')

-- A thread that does not fail.
fn ok() -> !str:
    res := ''
    scope |s|:
        fut := s.spawn(fetch, {'a'})
        res = fut.await()!
    return res
test.eq(ok()!, 'body of a')

-- A failing `!` of the body comes first: its error leaves the block, and the thread's error is dropped.
fn slow_fail() -> !void:
    time.sleep(time.millis(30))
    return error.Late

fn early() -> !void:
    return error.Early

fn first_error() -> !void:
    scope |s|:
        _ = s.spawn(slow_fail, {})
        early()!

test.eq(first_error().unwrap_error(), error.Early)

-- `return` joins first: the thread's error leaves the block instead of the statement.
fn return_joins() -> !int:
    scope |s|:
        _ = s.spawn(slow_fail, {})
        return 1
    return 2

test.eq(return_joins().unwrap_error(), error.Late)

-- `Scope.join` returns the thread's error once.
fn joined() -> !void:
    s := Scope.new()
    _ = s.spawn(slow_fail, {})
    s.join() !else |err|:
        test.eq(err, error.Late)
        s.join()!
        return
    test.fail()
joined()!

-- A thread that returns `!void`.
fn fails_void(fail bool) -> !void:
    if fail:
        return error.Failed

fn void_entry() -> !void:
    scope |s|:
        _ = s.spawn(fails_void, {false})
        _ = s.spawn(fails_void, {true})
test.eq(void_entry().unwrap_error(), error.Failed)

-- A fiber that holds a scope with a thread is cancelled after its sibling failed. Its scope cancels the thread and
-- waits for it with the thread instead of giving control back.
fn nap(ms int) -> int:
    time.sleep(time.millis(ms))
    return ms

fn holder() -> !void:
    scope |s|:
        _ = s.spawn(nap, {5000})
        time.sleep(time.millis(5000))

fn fails_soon() -> !void:
    time.sleep(time.millis(10))
    return error.Bad

fn cancelled_holder() -> !void:
    scope |s|:
        s.start(holder, {})
        s.start(fails_soon, {})

start := time.monotonic()
test.eq(cancelled_holder().unwrap_error(), error.Bad)
ms := (time.monotonic() - start).millis()
test.eq(ms >= 10, true)
test.eq(ms < 2000, true)

-- An entry that returns an `error` as its value does not fail the scope, and the closed set of the function holds.
fn gives_error() -> error:
    return error.Val

fn value_error() -> FetchError!str:
    res := ''
    scope |s|:
        fut := s.spawn(gives_error, {})
        res = fut.await().sym().name()
    return res
test.eq(value_error()!, 'Val')

--cytest: pass
