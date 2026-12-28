-- A `scope` call marks the slices in the payloads of its argument without checking the case. A borrow in a payload
-- is not followed: for another case its bytes are a number (`C.n(4096)`) or nothing (N-174).
type Q:
    rows [][]int
type W:
    p &Q
    s str
type C enum:
    case n int
    case w W
type T:
    c C
    k int
fn (scope &T) kk() -> scope &int:
    return &self.k
fn f():
    t := T{c: C.n(4096), k: 3}
    r := t.kk()
    print(r.*)
f()

type T2:
    w ?W
    k int
fn (scope &T2) kk() -> scope &int:
    return &self.k
fn g():
    t := T2{w: none, k: 4}
    r := t.kk()
    print(r.*)
g()

--cytest: pass
