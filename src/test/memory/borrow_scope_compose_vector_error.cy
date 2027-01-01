-- A `scope` function that returns an element of a vector (`&self.vs[0]`) gives an element whose lists no call marks,
-- so what another function borrows through it is inner (N-330).
type It:
    ns []int
type E:
    items []It
type H:
    vs [2]E
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) v0() -> scope &E:
    return &self.vs[0]
fn (scope &H) first() -> scope &It:
    return &self.v0().items[0]
fn main():
    h := H{vs: {E{items: {mk(1)}}, E{items: {mk(2)}}}}
    v := h.first()
    print(v.ns[0])

--cytest: error
--CompileError: `h.first()` can borrow into a list inside an element of a list or a vector that `first` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():17:10:
--    v := h.first()
--         ^~~~~~~~~
--
