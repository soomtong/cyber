-- A local can keep an element of a list that a branch borrows from a map entry: the mark looks the key up again only
-- when that branch ran (`sema_alias.BranchCond`, N-220). It was an error (N-320).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
fn main():
    m := Map[str, []It]{}
    zs := []It{mk(7)}
    key := 'a'
    v := &(if (m.contains(key)) &m[key] else &zs)[0].ns[0]
    print(v.*)
    m[key] = {mk(3)}
    u := &(if (m.contains(key)) &m[key] else &zs)[0].ns[0]
    print(u.*)

--cytest: pass
