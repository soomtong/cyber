use test

-- Lambdas made in functions and the bodies of lambdas (with `-Dmir -Dno-inline` the code generated through the MIR,
-- `src/mir_bc.zig`): a lambda without captures, closures of `^T` locals, of copies and of borrows, and captured
-- values read, written through and passed on.

type Point:
    x int
    y int

type Fn0 = fn() -> int
type Fn1 = fn(int) -> int

fn bump(p ^int, n int) -> int:
    p.* += n
    return p.*

-- No captures: a function pointer.
fn plain() -> int:
    f := fn(a int, b int) -> int => a * 10 + b
    return f(4, 2)

-- A `^T` local: the closure retains it, and writes reach the local.
fn counter() -> int:
    n := ^0
    inc := fn(k int) -> int:
        n.* += k
        return n.*
    _ = inc(3)
    _ = inc(4)
    return n.* * 100 + inc(1)

-- Copies of a struct and a `str`, made when the lambda is.
fn copies() -> str:
    pt := Point{x=1, y=2}
    name := 'pt' + '1'
    show := fn() -> str => '%{name}=%{pt.x},%{pt.y}'
    pt.x = 9
    name = 'other'
    return show()

-- A closure that leaves the function, over a parameter and a copy.
fn adder(base ^int, k int) -> Func[Fn1]:
    return |x| base.* + k + x

-- A pinned closure over a borrow.
fn borrowed() -> int:
    total := 5
    t := &total
    add := fn(v int) -> int:
        return t.* + v
    first := add(1)
    total = 50
    return first * 1000 + add(2)

-- A captured value as an argument, next to a call that changes what it points at: the pointer is read, the
-- pointee is read by the callee.
fn args() -> int:
    p := ^10
    f := fn() -> int => bump(p, 1) * 100 + bump(p, 2)
    return f()

-- The field of a captured `^T` struct, read and written.
fn fields() -> int:
    s := ^Point{x=3, y=4}
    swap := fn() -> int:
        t := s.x
        s.x = s.y
        s.y = t
        return s.x * 10 + s.y
    _ = swap()
    return swap()

-- A closure for each round of a loop, and one in a lambda.
fn rounds() -> int:
    var fs []Func[Fn0] = {}
    for 0..3 |i|:
        fs += fn() -> int => i + 1
    total := 0
    for fs |f|:
        total = total * 10 + f()
    make := fn(m int) -> Func[Fn0]:
        return |_| m * 2
    g := make(21)
    return total * 100 + g()

test.eq(plain(), 42)
test.eq(counter(), 708)
test.eq(copies(), 'pt1=1,2')
add := adder(^100, 20)
test.eq(add(3), 123)
test.eq(borrowed(), 6052)
test.eq(args(), 1113)
test.eq(fields(), 34)
test.eq(rounds(), 12342)

--cytest: pass
