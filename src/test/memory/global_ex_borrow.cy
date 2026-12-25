use test

-- A global value that owns no memory is lent by `&&`: an assignment to the global frees nothing that the borrow
-- points into.
type C:
    n int

type W:
    c C
    arr [2]C

fn (&&C) inc():
    self.n += 1

fn bump(c &&C):
    c.n += 1

global G C = {n: 0}
G.inc()
bump(&&G)
test.eq(2, G.n)

-- A field and a `[N]T` element stored in the global.
global H W = {c: {n: 0}, arr: {{n: 0}, {n: 0}}}
H.c.inc()
H.arr[1].inc()
bump(&&H.arr[1])
test.eq(1, H.c.n)
test.eq(2, H.arr[1].n)

-- Inside a function, and a callee that also changes the global by its name: both see the same memory.
fn touch(c &&C):
    G.n += 10
    c.n += 1

fn run():
    G.inc()
    touch(&&G)

run()
test.eq(14, G.n)

--cytest: pass
