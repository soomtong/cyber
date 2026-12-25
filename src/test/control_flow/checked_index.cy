use test

-- An index that a condition has checked needs no second check (`mir_prop.zig`). These are the cases where a check has to
-- stay, or where a value changes between the condition and its use.

fn sum(xs &[]int) -> int:
    t := 0
    i := 0
    while i < xs.len():
        t += xs[i]
        i += 1
    return t

-- A negative index passes `i < xs.len()`.
fn at_or(xs &[]int, i int, other int) -> int:
    if i >= 0 and i < xs.len():
        return xs[i]
    return other

fn back(xs &[]int) -> int:
    t := 0
    i := xs.len() - 1
    while i >= 0:
        t = t * 10 + xs[i]
        i -= 1
    return t

-- The list grows in its own loop: the length and the buffer are read again.
fn grow(n int) -> int:
    xs := []int{1}
    i := 0
    while i < xs.len():
        if xs.len() < n:
            xs.append(xs[i] + 1)
        i += 1
    return sum(&xs)

type Pair:
    a int
    b int

fn swap(p Pair) -> Pair:
    q := p
    q.a = p.b
    q.b = p.a
    return q

fn split(n int) -> ?Pair:
    if n < 0:
        return none
    return Pair{a: n / 10, b: n % 10}

fn digits(n int) -> int:
    if split(n) |p|:
        q := swap(p)
        return q.a * 100 + q.b
    return -1

-- A write through a pointer changes what a condition has read.
fn through(n int) -> int:
    limit := n
    p := &&limit
    i := 0
    turns := 0
    while i < limit:
        p.* = limit - 1
        i += 1
        turns += 1
    return turns

-- The copy keeps the old value when its source goes on.
fn fib(n int) -> int:
    a := 0
    b := 1
    for 0..n:
        old := a
        a = b
        b = old + b
    return a

fn count(xs &[]int, lo int, hi int) -> int:
    n := 0
    for 0..xs.len() |i|:
        inside := xs[i] >= lo and xs[i] < hi
        if inside or i == 0:
            n += 1
    return n

xs := []int{3, 1, 4, 1, 5}
test.eq(sum(&xs), 14)
test.eq(at_or(&xs, 4, -1), 5)
test.eq(at_or(&xs, 5, -1), -1)
test.eq(at_or(&xs, -1, -2), -2)
test.eq(back(&xs), 51413)
test.eq(grow(6), 21)
test.eq(digits(47), 704)
test.eq(digits(-1), -1)
test.eq(through(10), 5)
test.eq(fib(30), 832040)
test.eq(count(&xs, 1, 4), 3)

--cytest: pass
