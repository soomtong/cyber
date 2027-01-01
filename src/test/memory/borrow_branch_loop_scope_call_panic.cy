-- A loop over a span that a branch gives through a `scope` call marks the whole list that the call lends (N-338,
-- security review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn items(scope rs &[]It) -> scope [&]It:
    return rs.span()
fn firsts(scope rs &[]It) -> scope &It:
    return &rs[0]
fn main():
    xs := []It{mk(1), mk(20)}
    d := []int{5}
    k := 0
    for (if (k == 0) firsts(&xs).ns.span() else d.span()) |v|:
        t := xs
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `(if (k == 0) firsts(&xs).ns.span() else d.span())`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
