-- A function value that is lent as a `&OpaqueFunc` is borrowed like any other value (N-219).
use test

type Job:
    f Func[fn(int) -> int]
    n int

fn adder(n int) -> Func[fn(int) -> int]:
    r := ^n
    return fn(x int) -> int => x + r.*

fn apply(f &OpaqueFunc[fn(int) -> int], x int) -> int:
    return f(x)

fn count(f &OpaqueFunc[fn(int) -> int], n &&int) -> int:
    n.* = f(n.*)
    return n.*

fn twice(f &OpaqueFunc[fn(int) -> int], g &OpaqueFunc[fn(int) -> int]) -> int:
    return apply(f, 1) * 10 + apply(g, 1)

fn (&&Job) run() -> int:
    n := self.n
    self.n = count(self.f, &&n)
    return self.n

fn main():
    f := adder(1)
    test.eq(3, apply(f, 2))
    test.eq(3, apply(&f, 2))
    test.eq(6, apply(adder(4), 2))
    test.eq(22, twice(f, f))
    var o &OpaqueFunc[fn(int) -> int] = f
    test.eq(4, o(3))
    -- The borrow is one of the variable, like `&f`: it sees the new value.
    f = adder(2)
    test.eq(5, o(3))
    -- The borrow is over after its last use in a block.
    begin:
        var p &OpaqueFunc[fn(int) -> int] = f
        test.eq(6, p(4))
    job := Job{f: adder(5), n: 1}
    var q &OpaqueFunc[fn(int) -> int] = job.f
    job.n = 2
    test.eq(7, q(job.n))
    test.eq(7, job.run())
    if ?Func[fn(int) -> int](adder(7)) |g|:
        test.eq(8, apply(g, 1))
        g = adder(8)
        test.eq(9, apply(g, 1))
    fs := []Func[fn(int) -> int]{adder(1), adder(2)}
    sum := 0
    for fs |g|: sum += apply(g, 10)
    test.eq(23, sum)

--cytest: pass
