-- temp receiver sharing a global list
global gr [][]int = {}
type P:
    rows [][]int
fn h(a int, r &int):
    gr[0] = {}
    print(r.*)
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn main():
    gr = [][]int{{1, 2}}
    h(1, P{rows: gr}.fm())
