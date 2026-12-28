-- N-241: both calls should panic at `gr[0] = {}`. The result of a `scope` call marks the elements that its argument
-- lends only when a local keeps it. Passed straight to a call (`h(1, t.fm())`), or with a global reference as the
-- argument (`fstp(gp)`), it marks nothing, and the borrow reads freed memory.
global gr [][]int = {}
type P:
    rows [][]int
    k int
global gp ^P = ^P{rows: {}, k: 1}
fn h(a int, r &int):
    gr[0] = {}
    print(r.*)
fn fstp(scope t &P) -> scope &int:
    return &t.rows[0][1]
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn direct(rs [][]int):
    t := P{rows: rs, k: 1}
    h(1, t.fm())
fn global_ref():
    r := fstp(gp)
    gr[0] = {}
    print(r.*)
rs := [][]int{}
rs.append({1, 2})
gr = rs
direct(rs)
gr = [][]int{}
gr.append({3, 4})
gp.rows = gr
global_ref()
