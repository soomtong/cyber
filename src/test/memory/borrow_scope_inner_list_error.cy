-- A `scope` function that returns an element of a list inside an element of a list of its argument
-- (`&self.es[0].items[0]`) is called with only the outer list marked, so a local cannot keep what it returns, also
-- through another method that returns it (N-325). A call whose result is not kept is fine.
type It:
    ns []int
type E:
    items []It
type H:
    es []E
    its []It
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) fst() -> scope &It:
    return &self.es[0].items[0]
fn (scope &H) via() -> scope &It:
    return self.fst()
fn (scope &H) own() -> scope &It:
    return &self.its[0]
fn main():
    h := H{es: {E{items: {mk(5)}}}, its: {mk(1)}}
    print(h.fst().ns[0])
    o := h.own()
    print(o.ns[0])
    v := h.via()
    print(v.ns[0])

--cytest: error
--CompileError: `h.via()` can borrow into a list inside an element of a list or a vector that `via` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():24:10:
--    v := h.via()
--         ^~~~~~~
--
