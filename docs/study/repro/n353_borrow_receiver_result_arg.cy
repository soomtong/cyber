-- HOLE (pre-existing, not closed by N-345..N-347): the receiver of the scope call is a borrow (`t &P` parameter, or a
-- local `p := &t`). The result passed straight to a call marks nothing. Expected the panic that `hn(&t.n0().*)` gives.
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type P:
    its []It
global gi []It = {}
fn (scope &P) n0() -> scope &int:
    return &self.its[0].ns[0]
fn hn(r &int):
    gi[0] = mk(70)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(r.*)
fn via(t &P):
    hn(t.n0())
fn main():
    its := []It{mk(1), mk(2)}
    gi = its
    t := P{its: its}
    via(&t)
    p := &t
    hn(p.n0())
