-- A loop by value over the span that a trait method returns from a list inside an element (`self.rows[0].span()`)
-- marks the buffer that the span points into, so replacing that list through a copy in the body panics (N-327).
type It:
    ns []int
type Fst trait:
    fn items() -> scope [&]It
type B:
    with Fst
    rows [][]It
fn (scope &B) items() -> scope [&]It:
    return self.rows[0].span()
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn each(ds []^Dyn[Fst], b ^B) -> int:
    n := 0
    for ds[0].items() |it|:
        n += it.ns[0]
        t := b.rows
        t[0] = {mk(9)}
    return n
fn main():
    b := ^B{rows: {{mk(2), mk(3)}}}
    print(each({b}, b))

--cytest: panic
--panic: Cannot change `the elements of a list` while a call or a loop up the stack borrows `ds[0].items()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():19:9 each:
--        t[0] = {mk(9)}
--        ^
--@MainPath():23:11 main:
--    print(each({b}, b))
--          ^
--@MainPath(): main
