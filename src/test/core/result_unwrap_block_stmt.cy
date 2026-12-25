-- `f() !else |err|: block` as a statement: the block may reach its end when `f` gives no value.
use t 'test'
type E error:
    case Bad

fn f(fail bool) -> E!void:
    if fail:
        return error.Bad

fn g(fail bool) -> E!int:
    if fail:
        return error.Bad
    return 7

fn run() -> !int:
    f(true) !else |err|:
        print('handled %{err}')
    f(false) !else |err|:
        print('never')
    f(true) !else:
        print('no capture')
    n := g(true) !else |err|:
        print('expr %{err}')
        return -1
    return n

t.eq(-1, run()!)
-- Top level: the block reaches its end.
f(true) !else |err|:
    print('top %{err}')
for 0..2 |i|:
    f(i == 1) !else |err|:
        print('loop %{i} %{err}')
        continue
    print('ok %{i}')
s := 'moved'
f(true) !else |err|:
    t := s
    print(t)
print('end')

-- A `!` in the call goes where it would without the block: out of the function, or to the `try` around.
type Z error:
    case Worse
fn inner(fail bool) -> Z!bool:
    if fail:
        return error.Worse
    return true
fn h(b bool) -> E!void:
    return error.Bad
fn stmt_form() -> !int:
    h(inner(true)!) !else |err|:
        return 0
    return 1
t.eq(error.Worse, stmt_form().unwrap_error())
fn in_try() -> int:
    try:
        h(inner(true)!) !else |err|:
            return 4
        return 3
    else |err|:
        switch err:
            case error.Worse: return 2
fn in_try_ok() -> int:
    try:
        h(inner(false)!) !else |err|:
            t.eq(error.Bad, err)
        return 3
    else |err|:
        return 2
t.eq(2, in_try())
t.eq(3, in_try_ok())

-- A local that the body of a `try` moved before the call is not destructed again on the way of the call's `!`.
type R:
    with NoCopy
    name str
global deinits int = 0
fn (&R) @deinit():
    deinits += 1
fn consume(r R):
    pass
fn moved_before() -> !void:
    r := R{name: 'r'}
    try:
        consume(move r)
        h(inner(true)!) !else |err|:
            t.fail()
    else |err|:
        t.eq(error.Worse, err)
moved_before()!
t.eq(1, deinits)

--cytest: pass
