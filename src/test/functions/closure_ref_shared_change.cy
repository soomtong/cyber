use t 'test'

-- A lambda changes what a captured `^T` or borrow points to; a copy of the reference can be borrowed.
type P:
    x int

fn rdpp(p &^int) -> int:
    return p.*.*

fn wr(p &&int):
    p.* += 100

fn run() -> int:
    n := ^1
    p := ^P{x: 1}
    x := 3
    b := &x
    f := fn() -> int:
        n.* = 5
        p.x = 7
        b.* += 1
        wr(&&n.*)
        m := n
        return rdpp(&m) + p.x + b.*
    return f() * 1000 + n.* * 10 + x
t.eq(run(), 117054)

--cytest: pass
