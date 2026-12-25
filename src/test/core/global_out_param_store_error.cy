-- A function can not keep a borrow of a global for the caller through a borrow parameter: the caller sees no
-- `&G` to mark (N-53 review).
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

fn setg(out &&WH):
    out.p = &G

fn f():
    d := H{xs: {'d'.repeat(30)}}
    var w WH = WH{p: &d}
    setg(&&w)
    take(&w.p.xs[0])

f()

--cytest: error
--CompileError: `out` would keep a borrow of a global that manages memory for the caller, but the caller cannot check it. Take the borrow as an argument (`set(&&w, &G)`) instead.
--
--@MainPath():22:13:
--    out.p = &G
--            ^~
--
