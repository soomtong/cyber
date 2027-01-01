-- A call does not mark a list in a vector field of its `scope` argument (`vs [2][]It`), so a local cannot keep what a
-- `scope` function returns from such a list, also through a local in the function (N-326).
type It:
    ns []int
type H:
    vs [2][]It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn f(scope e &H) -> scope &It:
    p := &e.vs[0][0]
    return p
fn main():
    h := H{vs: {{mk(1)}, {mk(2)}}}
    print(f(&h).ns[0])
    v := &f(&h).ns[0]
    print(v.*)

--cytest: error
--CompileError: `f(&h)` can borrow into a list inside an element of a list or a vector that `f` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():15:11:
--    v := &f(&h).ns[0]
--          ^~~~~
--
