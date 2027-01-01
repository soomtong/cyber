-- Hole (old and new): a `scope` call whose argument is a branch expression, kept by a local, marks nothing.
-- Expected a panic at `t[0] = mk(100)` (or a compile error). Prints 1, 6148914691236517205, 7777.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn main():
    a := []It{mk(1), mk(2)}
    b := []It{mk(3), mk(4)}
    k := 0
    v := &first(if (k == 0) &a else &b).ns[0]
    print(v.*)
    t := a
    t[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    print(junk[0])
