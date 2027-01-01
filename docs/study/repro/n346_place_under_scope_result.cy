global gr [][]It = {}
type It:
    v  int
    ns []int
type P:
    rows [][]It
fn h(r &int):
    gr[0] = {}
    print(r.*)
fn hi(r &It):
    gr[0] = {}
    print(r.v)
fn hsp(r [&]int):
    gr[0] = {}
    print(r[0])
fn (scope &P) fit() -> scope &It:
    return &self.rows[0][0]
fn idi(scope r &It) -> scope &It:
    return r
fn main():
    rs := [][]It{{It{v: 7, ns: {8}}}}
    gr = rs
    t := P{rows: rs}
    h(&t.fit().ns[0])
