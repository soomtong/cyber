-- A `scope` function that returns what a trait method returns follows every implementation that a type declares with
-- `with`, not only those a check asked about, and a trait object in the type rule can hold anything (N-331).
type It:
    ns []int
type Fst trait:
    fn fst() -> scope &It
type B:
    with Fst
    rows [][]It
fn (scope &B) fst() -> scope &It:
    return &self.rows[0][0]
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn get(scope d &Dyn[Fst]) -> scope &It:
    return d.fst()
fn main():
    b := ^B{rows: {{mk(2), mk(3)}}}
    v := &get(&b.*).ns[0]
    print(v.*)

--cytest: error
--CompileError: `get(&b.*)` can borrow into a list inside an element of a list or a vector that `get` is lent, which the call does not mark, so the borrow cannot be checked while a local or a loop keeps it. Keep that inner list in a local first.
--
--@MainPath():18:11:
--    v := &get(&b.*).ns[0]
--          ^~~~~~~~~
--
