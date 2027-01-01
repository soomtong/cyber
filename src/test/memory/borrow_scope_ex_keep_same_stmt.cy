-- A local can keep what a `scope &&` call returns (`it := firstm(&&xs)`): an exclusive borrow of the list in the
-- statement is no assignment of it. A statement that assigns a field its borrow does not go through (`v, h.n =
-- &h.items[0].ns[0], 7`) is fine too (N-356 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn firstm(scope xs &&[]It) -> scope &&It:
    return &&xs[0]
fn findm(scope xs &&[]It, n int) -> scope ?&&It:
    if n < xs.len():
        return &&xs[n]
    return none
type HL:
    items []It
    n int
fn main():
    xs := []It{mk(1), mk(2)}
    it := firstm(&&xs)
    it.ns = {9}
    print(xs[0].ns[0])
    o := findm(&&xs, 1)
    if (o) |p|:
        p.ns = {7}
    print(xs[1].ns[0])
    d := 5
    var h HL = HL{items: {mk(3)}, n: 0}
    var v &int = &d
    v, h.n = &h.items[0].ns[0], 7
    print(v.*)
    print(h.n)

--cytest: pass
