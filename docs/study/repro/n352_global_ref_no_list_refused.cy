-- FP: scope call on a global ref returning a borrow of a plain field, type also has a list of lists
type P:
    n int
    rows [][]int
global gp ^P = ^P{n: 1, rows: {{1, 2}}}
fn cnt(scope t &P) -> scope &int:
    return &t.n
fn main():
    c := cnt(gp)
    print(c.*)
