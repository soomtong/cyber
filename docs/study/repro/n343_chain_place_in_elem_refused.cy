-- New false positive (N-330, conservative): (a) a place in a list of plain values inside the element that a `scope`
-- call returns, given to another `scope` call (`idi(&g.g0().ns[0])`); `n0(g.g0())` with the same borrow is accepted.
-- (b) a function that returns a field through a local or a branch counts as returning an element (`it0(g.fldl())`).
-- Old: 1, then the panic 'Cannot change `t[0]` while a local borrows `g`'. New: CompileError '... is lent a list
-- inside an element that `g0` returns ...'.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type E:
    items []It
type G:
    its []It
    f E
fn (scope &G) g0() -> scope &It:
    return &self.its[0]
fn (scope &G) fldl() -> scope &E:
    r := &self.f
    return r
fn it0(scope e &E) -> scope &It:
    return &e.items[0]
fn idi(scope e &int) -> scope &int:
    return e
fn main():
    g := G{its: {mk(1), mk(2)}, f: E{items: {mk(5)}}}
    v := idi(&g.g0().ns[0])
    w := &it0(g.fldl()).ns[0]
    print(v.*)
    print(w.*)
    t := g.its
    t[0] = mk(100)
    print(v.*)
