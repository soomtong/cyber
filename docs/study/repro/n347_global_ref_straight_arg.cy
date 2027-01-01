-- global reference receiver, passed straight
global gr [][]int = {}
type P:
    rows [][]int
global gp ^P = ^P{rows: {}}
fn h(a int, r &int):
    gr[0] = {}
    print(r.*)
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn main():
    gr = [][]int{{1, 2}}
    gp.rows = gr
    h(1, gp.fm())
