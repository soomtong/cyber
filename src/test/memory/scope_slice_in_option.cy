-- A `scope` call over an option or a choice that does not hold the slice marks nothing there, so the write passes
-- (N-174).
global gr [][]int = {}
type C enum:
    case rows [][]int
    case n int
type T:
    rows ?[][]int
    c C
    k int
fn (scope &T) kk() -> scope &int:
    return &self.k
fn (scope &T) snd() -> scope &int:
    switch self.c:
        case .rows |&r|: return &r.*[0][0]
        else: return &self.k
fn none_ok(rs [][]int):
    t := T{rows: none, c: C.n(1), k: 3}
    r := t.kk()
    gr[0] = {7}
    print(r.*)
    s := t.snd()
    gr[0] = {8}
    print(s.*)
    t2 := T{rows: rs, c: C.n(1), k: 4}
    s2 := t2.snd()
    print(s2.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
none_ok(rs)

--cytest: pass
