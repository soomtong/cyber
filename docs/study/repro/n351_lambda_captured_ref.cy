global gr [][]int = {}
type P:
    rows [][]int
type H:
    r ^P
fn (scope &P) fm() -> scope &int:
    return &self.rows[0][1]
fn main():
    rs := [][]int{{1, 2}}
    gr = rs
    p := ^P{rows: rs}
    f := fn():
        r := p.fm()
        gr[0] = {}
        print(r.*)
    f()
