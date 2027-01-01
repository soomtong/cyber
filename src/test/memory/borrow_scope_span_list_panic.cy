-- A span that a `scope` call returns over the elements of the list it lends marks that list, so a local can keep a
-- borrow of an element, and changing the element through a copy panics (N-323).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn spx(scope a &[]It) -> scope [&]It:
    return a.span()
fn main():
    xs := []It{mk(4)}
    ws := xs
    v := &spx(&ws)[0].ns[0]
    print(v.*)
    xs[0] = mk(9)
    print(v.*)

--cytest: panic
--panic: Cannot change `xs[0]` while a local borrows `ws`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:5 main:
--    xs[0] = mk(9)
--    ^
--@MainPath(): main
