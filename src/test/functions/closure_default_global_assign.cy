use t 'test'

-- A lambda in a struct field's default value does not see the locals of the code that writes the literal, so it
-- assigns the global of that name, also when that code has a local named the same.
global n ^int = ^1
global k int = 1

type S:
    v int = 0
    f fn() -> int = fn() -> int:
        n = ^5
        k = 7
        return n.* + k

fn run() -> int:
    n := ^3
    k := 2
    s := S{}
    return s.f() * 100 + n.* * 10 + k

t.eq(run(), 1232)
t.eq(n.*, 5)
t.eq(k, 7)

-- A captured `^T` where a place is read (`switch n:`) is read from a copy.
fn sw() -> int:
    n := ^4
    f := fn() -> int:
        switch n:
            else:
                return n.* * 25
    return f()
t.eq(sw(), 100)

-- A captured closure passed to a `&OpaqueFunc` parameter: the call borrows a copy.
fn apply(f &OpaqueFunc[fn(int) -> int], x int) -> int:
    return f(x)

fn hand() -> int:
    a := ^10
    g := fn(x int) -> int => x + a.*
    f := fn() -> int:
        return apply(g, 1)
    return f()
t.eq(hand(), 11)

--cytest: pass
