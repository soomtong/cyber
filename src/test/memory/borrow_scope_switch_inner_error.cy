-- A `switch` that captures what a `scope` call returns keeps it to the end of the statement, so a function that can
-- return a borrow into a list inside an element of what it is lent is refused there (N-332).
type It:
    ns []int
type E:
    items []It
type H:
    es []E
type Ch enum:
    case a &It
    case b int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn (scope &H) fst() -> scope Ch:
    return Ch.a(&self.es[0].items[0])
fn main():
    h := H{es: {E{items: {mk(5)}}}}
    switch h.fst():
        case .a |it|:
            print(it.ns[0])
        else:
            print(0)

--cytest: error
--CompileError: `h.fst()` can borrow into a list inside an element of a list or a vector that `fst` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():18:12:
--    switch h.fst():
--           ^~~~~~~
--
