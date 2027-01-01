-- A loop by borrow over a list in the element that a `scope` call returns (`for g0(&g).ns |&x|`) marks the list that
-- the call is lent for the loop (N-337).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn g0(scope g &[]It) -> scope &It:
    return &g[0]
fn main():
    g := []It{mk(1), mk(2)}
    for g0(&g).ns |&x|:
        t := g
        t[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(x.*)
        print(junk[0])
        break

--cytest: panic
--panic: Cannot change `t[0]` while a call or a loop up the stack borrows `g0(&g).ns`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():13:9 main:
--        t[0] = mk(100)
--        ^
--@MainPath(): main
