-- A loop over a builtin span of a branch value marks the lists that hold the place of the branch that ran (N-338,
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
    for (if (k == 0) &xs[0].ns else &d).span() |v|:
        t := xs
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `(if (k == 0) &xs[0].ns else &d).span()`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
