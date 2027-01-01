-- A default method that returns what an implementation returns from a list inside an element
-- (`&self.rows[0][0]`) is refused where its result is kept, as the implementation would be (N-335, N-331).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
type Fst trait:
    fn fst() -> scope &It
    fn via() -> scope &It:
        return self.fst()
type B:
    with Fst
    rows [][]It
fn (scope &B) fst() -> scope &It:
    return &self.rows[0][0]
fn main():
    b := B{rows: {{mk(2)}}}
    v := &b.via().ns[0]
    print(v.*)

--cytest: error
--CompileError: `b.via()` can borrow into a list inside an element of a list or a vector that `via` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():18:11:
--    v := &b.via().ns[0]
--          ^~~~~~~
--
