-- N-240: `gr[0] = {}` should panic. A `scope` call that lends an element of a managed slice inside a vector field
-- (`rows [2][][]int`) or a map value does not mark the elements, so a write through a copy frees what the borrow reads.
global gr [][]int = {}
type T:
    rows [2][][]int
fn (scope &T) fst() -> scope &int:
    return &self.rows[0][0][1]
fn f(rs [][]int):
    t := T{rows: {rs, rs}}
    r := t.fst()
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
f(rs)
