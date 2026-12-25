-- The locals of a multiple declaration that borrow a global place mark it (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick():
    gg, n := &G, 1
    take(&gg.xs[0])
    print(n)

pick()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 take:
--    G.xs = {}
--    ^
--@MainPath():16:5 pick:
--    take(&gg.xs[0])
--    ^
--@MainPath():19:1 main:
--pick()
--^
