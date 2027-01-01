-- A branch literal with a readable borrow and a borrow at a computed index (`P2{a: &c, b: &cl[k + 0]}`) is an error:
-- the place at the computed index cannot be found again after the statement (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
fn d0(scope c &D) -> scope &It:
    return &c.its[0]
fn dsp(scope c &D) -> scope [&]int:
    return c.its[0].ns.span()
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
type P2:
    a &D
    b &D
fn d2(scope p P2) -> scope &It:
    return &p.b.its[0]
fn main():
    c := md()
    e := md()
    cl := []D{md(), md()}
    k := 0
    v := &d2(if (k == 0) P2{a: &c, b: &cl[k + 0]} else P2{a: &e, b: &e}).ns[0]
    t := cl[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: A branch of `if (k == 0) P2{a: &c, b: &cl[k + 0]} else P2{a: &e, b: &e}` borrows a place that cannot be found again after the statement, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():27:14:
--    v := &d2(if (k == 0) P2{a: &c, b: &cl[k + 0]} else P2{a: &e, b: &e}).ns[0]
--             ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
