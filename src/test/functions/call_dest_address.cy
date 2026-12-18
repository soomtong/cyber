use test

-- `s = f(&s)`: the assignment happens after the call. Code that runs in the callee after its result is made (here a
-- destructor) still sees and changes the old value of `s` through the pointer, and the result is not mixed into it.
-- Only for the MIR generator on a 64-bit target: the tree generator makes `s` the return slot (N-98).

type S:
    a int
    b int

type Guard:
    p &S

fn (&Guard) @deinit():
    self.p.a = 100

fn f(p &S) -> S:
    g := Guard{p=p}
    return S{a=8, b=9}

s := S{a=1, b=2}
s = f(&s)
test.eq(s.a, 8)
test.eq(s.b, 9)

fn inner() -> int:
    t := S{a=1, b=2}
    t = f(&t)
    return t.a * 10 + t.b

test.eq(inner(), 89)

--cytest: pass
