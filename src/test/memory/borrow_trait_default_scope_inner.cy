use t 'test'

-- A default method that returns what an implementation returns from a list inside an element (`&self.rows[0][0]`) is
-- refused where its result is kept, as the implementation would be (N-335, N-331). The local marks what the borrow
-- or the span that it keeps points to (`holdScopeResult`, N-343), so it keeps them.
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
    t.eq(v.*, 2)

--cytest: pass
