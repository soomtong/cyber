-- A local that keeps a borrow of a global place through a branch value marks the place while it lives (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick(c bool):
    o := ?&H(none)
    g1 := o ?else &G
    print(g1.xs.len())
    -- `g1` is done: the change is fine.
    G.xs = {'a'.repeat(30)}
    gg := if (c) &G else &G
    take(&gg.xs[0])

pick(true)

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 take:
--    G.xs = {}
--    ^
--@MainPath():21:5 pick:
--    take(&gg.xs[0])
--    ^
--@MainPath():23:1 main:
--pick(true)
--^
