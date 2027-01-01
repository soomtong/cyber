-- A loop over what a `scope` trait method returns for a nested branch expression of struct borrows marks the lists
-- of the struct of the branches that ran (N-357 review).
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
    fn tsp(scope c &D) -> scope [&]int
type Z:
    with Tr
    n int
fn (&Z) t0(scope c &D) -> scope &It:
    return &c.its[0]
fn (&Z) tsp(scope c &D) -> scope [&]int:
    return c.its[0].ns.span()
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
    for tz.tsp(if (k == 0) (if (j == 0) pc else &f) else &e) |v|:
        gi[0] = mk(100)
        junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
        print(v)
        k += junk[0] - 7777

--cytest: panic
--panic: Cannot change `gi[0]` while a call or a loop up the stack borrows `if (k == 0) (if (j == 0) pc else &f) else &e`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():39:9 main:
--        gi[0] = mk(100)
--        ^
--@MainPath(): main
