-- Hole (old and new): a loop by borrow over a list in the element that a `scope` call returns (`for g0(&g).ns |&x|`)
-- does not mark the list that the call was lent (N-332/N-334 leave it: `markOuterSlices` stops at a program call).
-- Expected a panic at `t[0] = mk(100)`. Prints 6148914691236517205, 7777.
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
