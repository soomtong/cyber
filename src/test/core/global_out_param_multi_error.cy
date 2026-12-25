-- `out.p, n = &G, 1` through a borrow parameter is rejected like `out.p = &G` (N-58 review).
type H:
    xs []str
    n int
global G H = H{xs: {'g'.repeat(30)}, n: 1}
global K H = H{xs: {'k'.repeat(30)}, n: 2}
fn take(r &str):
    G.xs = {}
    print(r.*)

type W:
    p ?&H

fn setp(out &&W):
    var n int = 0
    out.p, n = &G, 1
    print(n)

fn f():
    w := W{p: none}
    setp(&&w)
    G.xs = {}
    print(w.p.?.xs.len())

f()

--cytest: error
--CompileError: `out` would keep a borrow of a global that manages memory for the caller, but the caller cannot check it. Take the borrow as an argument (`set(&&w, &G)`) instead.
--
--@MainPath():16:16:
--    out.p, n = &G, 1
--               ^~
--
