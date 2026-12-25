-- A borrow local that a multiple assignment rebinds to a global (`g, n = &G, 1`) has no owner local, like `g = &G`:
-- the global keeps its runtime mark (N-58, the compiler used to panic).
type H:
    xs []str
    n  int

global G H = H{xs: {'g'.repeat(30)}, n: 1}
global K H = H{xs: {'k'.repeat(30)}, n: 2}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn f():
    var g &H = &K
    var n int = 0
    g, n = &G, 1
    take(&g.xs[0])

f()

--cytest: panic
--panic: Cannot change `G.xs` while a local borrows `G`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 take:
--    G.xs = {}
--    ^
--@MainPath():18:5 f:
--    take(&g.xs[0])
--    ^
--@MainPath():20:1 main:
--f()
--^
