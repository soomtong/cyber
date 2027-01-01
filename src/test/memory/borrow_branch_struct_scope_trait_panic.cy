-- A branch expression of struct borrows, also in a local (`pc`), lent to a `scope` trait method marks the lists of
-- the struct of the branch that ran (N-357 review).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type D:
    its []It
fn d0(scope c &D) -> scope &It:
    return &c.its[0]
fn dsp(scope c &D) -> scope [&]int:
    return c.its[0].ns.span()
fn (scope &D) m0() -> scope &It:
    return &self.its[0]
type Tr trait:
    fn t0(scope c &D) -> scope &It
type Z:
    with Tr
    n int
fn (&Z) t0(scope c &D) -> scope &It:
    return &c.its[0]
fn md() -> D:
    return D{its: {mk(1), mk(2)}}
global gi []It = {}
fn main():
    c := md()
    e := md()
    f := md()
    gi = c.its
    pc := &c
    pe := &e
    var tz ^Dyn[Tr] = ^Z{n: 1}
    k := 0
    j := 0
    v := &tz.t0(if (k == 0) pc else &e).ns[0]
    gi[0] = mk(100)
    junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
    print(v.*)

--cytest: panic
--panic: Cannot change `gi[0]` while a local borrows `pc`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():36:5 main:
--    gi[0] = mk(100)
--    ^
--@MainPath(): main
