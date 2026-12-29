use test

-- A lambda keeps `sink` on its parameters, so its type is the type of a function declared the same way and an argument
-- of a variable moves into it (N-265).
global live int = 0
type R:
    n int
fn mk(n int) -> R:
    live += 1
    return R{n: n}
fn (&R) @deinit():
    live -= 1
fn apply(f fn(sink R) -> int, sink r R) -> int:
    return f(move r)
fn takes(sink r R) -> int:
    return r.n

fn run():
    -- A declared lambda with `sink`, called directly.
    f := fn(sink r R) -> int:
        return r.n
    a := mk(1)
    test.eq(1, f(a))
    test.eq(0, live)
    -- Expression form fits a function type with `sink`.
    var g fn(sink R) -> int = fn(sink r R) => r.n
    test.eq(2, g(mk(2)))
    test.eq(0, live)
    -- Block lambda as an argument.
    blk := fn(sink r R) -> int:
        return r.n + 0
    test.eq(3, apply(blk, mk(3)))
    test.eq(0, live)
    -- An inferred lambda takes `sink` from the target.
    test.eq(4, apply(|r| r.n, mk(4)))
    test.eq(0, live)
    -- A declared function and a lambda have the same type.
    var h fn(sink R) -> int = takes
    h = fn(sink r R) => r.n * 2
    test.eq(10, h(mk(5)))
    test.eq(0, live)
    -- The lambda moves its parameter on.
    keep := ^Array[R]{}
    k := fn(sink r R) -> void:
        keep.* << move r
    k(mk(6))
    test.eq(1, live)
    test.eq(6, keep[0].n)
run()
test.eq(0, live)
--cytest: pass
