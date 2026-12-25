-- A struct literal that shows another place beside a branch value that borrows a global place marks both (N-53
-- review).
type H:
    xs []str

type WH:
    p &H

type W2:
    a &H
    b &H

global G H = H{xs: {'g'.repeat(30)}}

global K H = H{xs: {'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn f(c bool):
    w := W2{a: &K, b: if (c) &G else &G}
    take(&w.b.xs[0])

f(true)

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():18:5 take:
--    G.xs = {}
--    ^
--@MainPath():23:5 f:
--    take(&w.b.xs[0])
--    ^
--@MainPath():25:1 main:
--f(true)
--^
