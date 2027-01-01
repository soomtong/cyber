-- A loop by value over a span of a list in an element of another list (`xs[0].ns.span()`, `xs[0].ns.span()[1..]`)
-- marks that outer list, so replacing the element through a copy in the body panics (N-334).
type V:
    ns []int
fn mkv(n int) -> V:
    return V{ns: {n, n + 1, n + 2}}
fn main():
    xs := []V{mkv(1), mkv(2)}
    for xs[0].ns.span()[1..] |v|:
        print(v)
    for xs[0].ns.span() |v|:
        t := xs
        t[0] = mkv(100)
        print(v)

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `xs[0].ns.span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 main:
--        t[0] = mkv(100)
--        ^
--@MainPath(): main
