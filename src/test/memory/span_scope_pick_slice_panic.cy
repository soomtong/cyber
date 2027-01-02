-- A `scope` function takes a slice as a span and returns a borrow into an element of an element (N-230). The call
-- marks only the outer slice, but a local that keeps the borrow marks what it points to (N-343, N-370), so a change
-- of the inner list through a copy panics.
fn pick(scope cs [&][]str) -> scope &str:
    return &cs[0][0]
fn main():
    xs := [][]str{{"a".repeat(30)}, {"b".repeat(30)}}
    ys := xs
    t := pick(xs)
    ys[0] = {"z".repeat(40)}
    print(t.*)


--cytest: panic
--panic: Cannot change `ys[0]` while a local borrows `xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 main:
--    ys[0] = {"z".repeat(40)}
--    ^
--@MainPath(): main
