-- `?else` and `!else` lent to a `scope` call mark only the side that gave the value: the list of the other side can
-- change (N-356).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
fn first(scope xs &[]It) -> scope &It:
    return &xs[0]
fn fl(scope xs &[]It, n int) -> scope !&[]It:
    if n > 5:
        return error.Big
    return xs
global ga []It = {}
global gb []It = {}
fn main():
    a := []It{mk(1), mk(2)}
    ga = a
    b := []It{mk(3)}
    gb = b
    var o ?&[]It = &b
    v := &first(o ?else &a).ns[0]
    ga[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)
    n := 9
    w := &first(fl(&b, n) !else &a).ns[0]
    gb[0] = mk(200)
    print(w.*)

--cytest: pass
