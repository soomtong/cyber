-- optional global ref
global gr [][]int = {}
type P:
    rows [][]int
global gp ?^P = none
fn fstp(scope t &P) -> scope &int:
    return &t.rows[0][1]
fn main():
    gr.append({3, 4})
    gp = ^P{rows: gr}
    r := fstp(gp.?)
    gr[0] = {}
    print(r.*)
