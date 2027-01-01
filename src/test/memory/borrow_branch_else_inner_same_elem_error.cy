-- A `scope` call that lends a struct with a list of `It` and a list of elements that hold lists of `It` can return
-- either, so `inn(&s, n) ?else &a` gives a list that the branch cannot tell (N-361 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Out:
    its []It
type S:
    xs []It
    outs []Out
fn inn(scope s &S, n int) -> scope ?&[]It:
    if n > 5:
        return none
    return &s.outs[0].its
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
global go []Out = {}
global gi []It = {}
fn main():
    a := []It{mk(1)}
    s := S{xs: {mk(2)}, outs: {Out{its: {mk(3)}}}}
    gi = s.outs[0].its
    n := 1
    v := &first(inn(&s, n) ?else &a).ns[0]
    gi[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: error
--CompileError: `inn(&s, n) ?else &a` gives a list that a branch expression cannot tell, so what the call returns from it cannot be checked. Keep the value of the branch expression in a local first.
--
--@MainPath():25:17:
--    v := &first(inn(&s, n) ?else &a).ns[0]
--                ^~~~~~~~~~~~~~~~~~~
--
