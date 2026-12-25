-- A borrow of a global that a call writes into a local through a `&&` parameter marks the global (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn setp(out &&WH, scope g &H):
    out.p = g

fn pick():
    d := H{xs: {'d'.repeat(30)}}
    var w WH = WH{p: &d}
    setp(&&w, &G)
    take(&w.p.xs[0])

pick()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 take:
--    G.xs = {}
--    ^
--@MainPath():21:5 pick:
--    take(&w.p.xs[0])
--    ^
--@MainPath():23:1 main:
--pick()
--^
