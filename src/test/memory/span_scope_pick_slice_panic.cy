-- A `scope` function takes a slice as a span and returns a borrow into an element of an element. The local that
-- keeps the borrow marks the elements of the slice, so replacing one through a copy panics (N-230).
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
--@MainPath():9:5 main:
--    ys[0] = {"z".repeat(40)}
--    ^
--@MainPath(): main
