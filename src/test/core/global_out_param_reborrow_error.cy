-- A borrow of a parameter's target (`o := &&out.*`) can not keep a borrow of a global for the caller either (N-53
-- review).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30)}}

fn setg(out &&WH):
    o := &&out.*
    o.p = &G

fn f():
    d := H{xs: {'d'.repeat(30)}}
    var w WH = WH{p: &d}
    setg(&&w)
    print(w.p.xs[0])

f()

--cytest: error
--CompileError: `out` would keep a borrow of a global that manages memory for the caller, but the caller cannot check it. Take the borrow as an argument (`set(&&w, &G)`) instead.
--
--@MainPath():13:11:
--    o.p = &G
--          ^~
--
