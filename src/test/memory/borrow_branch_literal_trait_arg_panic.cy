-- A branch expression converted to a trait object in a literal passed to a call marks the list of the branch that ran
-- (N-356, security review).
type Get trait:
    fn get() -> int
type It:
    with Get
    ns []int
fn (&It) get() -> int:
    return self.ns[0]
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type W:
    g &Dyn[Get]
global gx []It = {}
fn gw(w W):
    gx[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(w.g.get())
fn main():
    xs := []It{mk(1), mk(2)}
    gx = xs
    d := mk(5)
    k := 0
    gw(W{g: if (k == 0) &xs[0] else &d})

--cytest: panic
--panic: Cannot change `gx[0]` while a call or a loop up the stack borrows `W{g: if (k == 0) &xs[0] else &d}`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():16:5 gw:
--    gx[0] = mk(100)
--    ^
--@MainPath():24:5 main:
--    gw(W{g: if (k == 0) &xs[0] else &d})
--    ^
--@MainPath(): main
