use test

-- Calls of function values in functions that run their own code (with `-Dno-inline` the code generated through
-- the MIR, `src/mir_bc.zig`): function pointers (`call_ptr`), function unions (`call_union`), making them, and the
-- release of a function union at the end of a local.

type Pair:
    a int
    b int

type Fail error:
    case Odd

fn add1(x int) -> int:
    return x + 1

fn dbl(x int) -> int:
    return x * 2

fn swap(p Pair) -> Pair:
    return {a: p.b, b: p.a}

fn even(x int) -> Fail!int:
    if x % 2 == 1:
        return error.Odd
    return x

fn twice(f fn(int) -> int, x int) -> int:
    return f(f(x))

fn pick(first bool) -> fn(int) -> int:
    if first:
        return add1
    return dbl

test.eq(twice(add1, 3), 5)
test.eq(twice(pick(false), 3), 12)

-- A struct result, and a result written to a field.
fn swapped(f fn(Pair) -> Pair, a int, b int) -> Pair:
    var p Pair = {a: 0, b: 0}
    p = f({a: a, b: b})
    var q Pair = {a: 0, b: 0}
    q.a = f(p).a
    return {a: p.a * 10 + p.b, b: q.a}

r := swapped(swap, 1, 2)
test.eq(r.a, 21)
test.eq(r.b, 1)

-- Discarded results.
global counter int = 0

fn bump(n int) -> int:
    counter += n
    return counter

fn note(n int):
    counter += n

fn bump_all(f fn(int) -> int, g fn(int)):
    _ = f(1)
    g(2)

bump_all(bump, note)
test.eq(counter, 3)

-- The callee is read before the arguments run.
fn swap_to(f &fn(int) -> int, x int) -> int:
    f.* = dbl
    return x

fn order(x int) -> int:
    var f fn(int) -> int = add1
    return f(swap_to(&f, x))

test.eq(order(5), 6)

-- Function unions: a function pointer boxed, a closure, and the error set of the result.
fn apply(f Func[fn(int) -> int], x int) -> int:
    return f(x)

fn boxed(x int) -> int:
    var f Func[fn(int) -> int] = add1
    return f(x) + apply(f, x)

test.eq(apply(add1, 4), 5)
test.eq(boxed(4), 10)
n := 10
test.eq(apply(|x| x + n, 5), 15)

fn check(f Func[fn(int) -> Fail!int], x int) -> int:
    v := f(x) !else |err|:
        return -1
    return v

test.eq(check(even, 4), 4)
test.eq(check(even, 3), -1)

fn check_ptr(f fn(int) -> Fail!int, x int) -> int:
    v := f(x) !else |err|:
        return -1
    return v

test.eq(check_ptr(even, 6), 6)
test.eq(check_ptr(even, 7), -1)

--cytest: pass
