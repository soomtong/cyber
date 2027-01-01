-- A `scope` call that gives a borrow of a struct as the value side of `?else` (`fd(&cl, 0) ?else &e` of `scope ?&D`) can
-- point into an element of the list it is lent, at an index that is not known, so a kept result is an error (N-357 review).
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
fn fd(scope ds &[]D, n int) -> scope ?&D:
    if n < ds.len():
        return &ds[n]
    return none
fn main():
    e := md()
    cl := []D{md(), md()}
    v := &d0(fd(&cl, 0) ?else &e).ns[0]
    t := cl[0].its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: A branch of `fd(&cl, 0) ?else &e` can borrow into a list inside an element of a list that a call is lent, which cannot be found again after the statement, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():24:14:
--    v := &d0(fd(&cl, 0) ?else &e).ns[0]
--             ^~~~~~~~~~~~~~~~~~~
--
