-- A loop over a span that a branch gives marks the lists that hold the place of the branch that ran only: the list of
-- the other branch can change (N-338).
use test

type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    xs := []It{mk(1), mk(20)}
    d := []int{5, 6}
    k := 1
    for (if (k == 0) xs[0].ns.span() else d.span()) |v|:
        t := xs
        t[0] = mk(100)
        print(v)
    test.eq(100, xs[0].ns[0])

--cytest: pass
