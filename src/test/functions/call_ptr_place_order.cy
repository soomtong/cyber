use test

-- Pointer places and the order of arguments in functions that run their own code (with `-Dmir -Dno-inline` the
-- code generated through the MIR, `src/mir_bc.zig`).

fn five() -> int:
    return 5

-- `p.* = f()`: the call's result goes through a temporary to the place behind the pointer.
fn setcall(p &&int):
    p.* = five()

v := 3
setcall(&&v)
test.eq(v, 5)

-- An argument that is a local is read before the arguments after it run.
fn setp(p &&int, v int) -> int:
    p.* = v
    return 3

fn two(a int, b int) -> int:
    return a * 1000 + b

fn order() -> int:
    x := 1
    return two(x, setp(&&x, 7))

test.eq(order(), 1003)

-- `switch p.*` borrows the value behind a `&&int` as a `&int`.
fn by_ex(p &&int) -> int:
    switch p.*:
        case 1: return 10
        else: return 0

x := 1
test.eq(by_ex(&&x), 10)

-- A range case of a narrow control compares it with an `int` constant.
fn narrow(n i8) -> int:
    switch n:
        case 1..3: return 1
        else: return 2

test.eq(narrow(2), 1)
test.eq(narrow(5), 2)

--cytest: pass
