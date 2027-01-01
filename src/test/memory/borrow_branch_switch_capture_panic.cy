-- A `switch` over a branch expression marks, in the cases that borrow from it, the lists that the branch that ran
-- lends, as a `switch` over the place itself does (N-340).
type It:
    ns []int
fn mk(n int) -> It:
    return It{ns: {n, n + 1, n + 2, n + 3, n + 4, n + 5, n + 6, n + 7}}
type Ch enum:
    case a It
    case b int
type C:
    cs []Ch
fn c0(scope c &C) -> scope &Ch:
    return &c.cs[0]
fn c1(scope c &C) -> scope &Ch:
    return &c.cs[1]
fn main():
    c := C{cs: {Ch.a(mk(1)), Ch.a(mk(2))}}
    e := C{cs: {Ch.a(mk(5)), Ch.a(mk(6))}}
    k := 0
    switch (if (k == 0) c0(&c) else c1(&c)).*:
        case .a |&it|:
            v := &it.ns[0]
            print(v.*)
            t := c.cs
            t[0] = Ch.a(mk(100))
            junk := []int{7777, 7777, 7777, 7777, 7777, 7777, 7777, 7777}
            print(v.*)
        else: pass

--cytest: panic
--panic: Cannot change `t[0]` while a local borrows `(if (k == 0) c0(&c) else c1(&c)).*`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():25:13 main:
--            t[0] = Ch.a(mk(100))
--            ^
--@MainPath(): main
