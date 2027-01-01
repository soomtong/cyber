-- exclusive result
global gr [][]int = {}
type P:
    rows [][]int
fn h(a int, r &&int):
    gr[0] = {}
    r.* = 5
    print(r.*)
fn (scope &&P) fm() -> scope &&int:
    return &&self.rows[0][1]
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    t := P{rows: rs}
    h(1, t.fm())
