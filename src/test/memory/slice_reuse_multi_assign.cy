use test

-- In a multiple assignment, `xs, n = xs.appended(v), n + 1` reuses the buffer of `xs` like `xs = xs.appended(v)`.

fn eat(xs []int) -> []int:
    return xs.appended(9)

fn f(n int) -> !int:
    if n < 0:
        return error.Neg
    return n

fn run() -> !void:
    xs := []int{1}
    n := 0
    -- A loop grows the buffer a few times, not once for each element.
    q := as[int] xs.ptr
    grown := 0
    for 0..100 |i|:
        xs, n = xs.appended(i), n + 1
        if as[int] xs.ptr != q:
            grown += 1
            q = as[int] xs.ptr
    test.eq(101, xs.len())
    test.eq(100, n)
    test.eq(true, grown < 10)

    -- Another right side names the local: a copy, and it reads the old value.
    xs, n = xs.appended(7), xs.len()
    test.eq(102, xs.len())
    test.eq(101, n)

    -- Another value that shares the buffer is unchanged.
    ys := xs
    xs, n = xs.appended(8), 0
    test.eq(102, ys.len())
    test.eq(103, xs.len())

    -- A right side that can leave the statement: a copy, and the values are as before.
    xs, n = xs.appended(5), f(3)!
    test.eq(104, xs.len())
    test.eq(3, n)

    -- A move of the local in its own right side, from a loop body.
    r := []int{}
    for 0..2:
        r, n = eat(move r), n + 1
    test.eq(2, r.len())
    test.eq(5, n)

run()!

--cytest: pass
