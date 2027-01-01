-- HOLE (pre-existing): a scope result that is an option or a borrow container (or is wrapped into one) passed straight to a call is unmarked. Last line is the call.
global gr [][]It = {}
global gsk []int = {}
type It:
    v  int
    ns []int
type P:
    rows [][]It
type V:
    r &It
type Sh trait:
    fn take(r &It)
type K:
    with Sh
    n int
fn (&K) take(r &It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.ns[0])
fn (&K) mtake(r &It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.ns[0])
fn (&It) show():
    gr[0] = {}
    gsk = {91, 92, 93}
    print(self.ns[0])
fn ho(r ?&It):
    gr[0] = {}
    gsk = {91, 92, 93}
    if r |x|:
        print(x.ns[0])
fn hv(w V):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(w.r.ns[0])
fn hi(r &It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.ns[0])
fn hi2(a int, r &It) -> int:
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.ns[0])
    return 1
fn hg[T Any](r &T):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(r.ns[0])
fn hsp(rs [&]&It):
    gr[0] = {}
    gsk = {91, 92, 93}
    print(rs[0].ns[0])
fn (scope &P) fit() -> scope &It:
    return &self.rows[0][0]
fn (scope &P) ofit() -> scope ?&It:
    return &self.rows[0][0]
fn (scope &P) vw() -> scope V:
    return V{r: &self.rows[0][0]}
fn (scope &P) efit() -> scope !&It:
    return &self.rows[0][0]
fn dyn_take(d &Dyn[Sh], t &P):
    d.take(t.fit())
fn mkp() -> P:
    rs := [][]It{{It{v: 7, ns: {8, 9, 10}}, It{v: 17, ns: {18}}}}
    gr = rs
    return P{rows: rs}
fn main():
    t := mkp()
    k := K{n: 1}
    f := hi
    fl := fn(r &It):
        gr[0] = {}
        gsk = {91, 92, 93}
        print(r.ns[0])
    ho(t.fit())
