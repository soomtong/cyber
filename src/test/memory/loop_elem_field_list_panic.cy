-- A loop over a list in an element of another list (`xs[0].ns`) marks the buffer of the outer list too, also when the
-- inner list's elements own nothing. Replacing that element through a copy in the body panics (N-334).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := []It{mk(1)}
    n := 0
    for xs[0].ns |&v|:
        n += v.*
    print(n)
    for xs[0].ns |x|:
        t := xs
        t[0] = mk(100)
        print(x)

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `xs[0].ns`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():15:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
