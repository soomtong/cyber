use test

type A error:
    case X
type B error:
    case Y

fn fails_a(log ^ArrayStore[str]) -> A!void:
    log << 'a'
    suspend
    return error.X

fn fails_b(log ^ArrayStore[str], fail bool) -> B!void:
    log << 'b'
    if fail:
        return error.Y

fn quiet(log ^ArrayStore[str]):
    log << 'quiet'

-- A fiber of a scope can return `E!void`.
fn direct(log ^ArrayStore[str]) -> !void:
    s := Scope.new()
    s.start(fails_a, {log})
    s.join()!

fn check_direct():
    log := ^ArrayStore[str]{}
    test.eq(direct(log).unwrap_error(), error.X)
check_direct()

-- The error of the block has the error sets of the fibers that `s.start` starts.
fn one(log ^ArrayStore[str]) -> A!void:
    scope |s|:
        s.start(fails_a, {log})
        test.eq(s.active(), 1)

fn check_one():
    log := ^ArrayStore[str]{}
    one(log) !else |err|:
        test.eq(type.name(type.of(err)), 'A')
        test.eq(err, error.X)
        return
    panic('not reached')
check_one()

-- Two sets give their union. A `void` fiber adds nothing.
fn both(log ^ArrayStore[str], fail_b bool) -> (A || B)!void:
    scope |s|:
        s.start(quiet, {log})
        s.start(fails_b, {log, fail_b})
        s.start(fails_a, {log})

fn check_both():
    log := ^ArrayStore[str]{}
    try:
        both(log, true)!
    else |err|:
        test.eq(type.name(type.of(err)), 'A || B')
        test.eq(err, error.Y)
    test.eq(log.len(), 2)
    test.eq(both(log, false).unwrap_error(), error.X)
check_both()

-- Only `void` fibers: nothing fails.
fn quiet_only(log ^ArrayStore[str]) -> A!int:
    scope |s|:
        s.start(quiet, {log})
        s.start(quiet, {log})
    return log.len()

fn check_quiet_only():
    log := ^ArrayStore[str]{}
    test.eq(quiet_only(log) !else 0, 2)
check_quiet_only()

-- A failing `!` of the body, and a `return` in a loop: the `return` joins the fibers of the earlier rounds, and
-- its error is the union too.
fn check_b(fail bool) -> B!void:
    if fail:
        return error.Y

fn rounds(log ^ArrayStore[str], n int, fail int) -> (A || B)!int:
    scope |s|:
        for 0..n |i|:
            if i == 2:
                return i
            check_b(i == fail)!
            s.start(fails_b, {log, false})
    return n

fn check_rounds():
    log := ^ArrayStore[str]{}
    test.eq(rounds(log, 5, -1) !else -1, 2)
    test.eq(log.len(), 2)
    test.eq(rounds(log, 1, -1) !else -1, 1)
    _ = rounds(log, 5, 1) !else |err|:
        test.eq(err, error.Y)
        return
    panic('not reached')
check_rounds()

-- In a `try` block the `else` block gets the union too.
fn in_try(log ^ArrayStore[str]) -> str:
    try:
        scope |s|:
            s.start(fails_b, {log, true})
    else |err|:
        return '%{type.name(type.of(err))} %{err}'
    return 'none'

fn check_try():
    log := ^ArrayStore[str]{}
    test.eq(in_try(log), 'B error.Y')
check_try()

--cytest: pass
