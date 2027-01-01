-- Branch expressions whose value is no borrow give their `_branch` field back, and a statement takes a new `_branch` local
-- when the free fields are fewer than its branch expressions, so the inner `if` of a map entry has its own field and the
-- key is not looked up when it is absent (N-220, review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1}}
global gl []It = {}
global gz []It = {}
fn main():
    m := Map[str, []It]{}
    ls := []It{mk(3)}
    gl = ls
    m['a'] = ls
    zs := []It{mk(7)}
    gz = zs
    ws := []It{mk(9)}
    key := 'b'
    a := 1
    v1 := if (a == 1) 1 else 0
    v2 := if (a == 1) 2 else 0
    v3 := if (a == 1) 3 else 0
    v4 := if (a == 1) 4 else 0
    v5 := if (a == 1) 5 else 0
    v6 := if (a == 1) 6 else 0
    v7 := if (a == 1) 7 else 0
    v8 := if (a == 1) 8 else 0
    v9 := if (a == 1) 9 else 0
    v10 := if (a == 1) 10 else 0
    v11 := if (a == 1) 11 else 0
    v12 := if (a == 1) 12 else 0
    v13 := if (a == 1) 13 else 0
    v14 := if (a == 1) 14 else 0
    v15 := if (a == 1) 15 else 0
    v := &(if (a == 1) (if (m.contains(key)) &m[key] else &zs) else &ws)[0].ns[0]
    print(v.*)

--cytest: pass
