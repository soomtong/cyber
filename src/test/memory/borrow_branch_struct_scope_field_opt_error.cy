-- The payload of an option that is not in a local (`h.oc ?else &e` of `oc ?&D`) as the `scope` argument of a call whose
-- result a local keeps is an error (N-357 review).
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
type HO:
    oc ?&D
fn main():
    c := md()
    e := md()
    var h HO = HO{oc: &c}
    v := &d0(h.oc ?else &e).ns[0]
    t := c.its
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: A branch of `h.oc ?else &e` borrows a place that cannot be found again after the statement, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():23:14:
--    v := &d0(h.oc ?else &e).ns[0]
--             ^~~~~~~~~~~~~
--
