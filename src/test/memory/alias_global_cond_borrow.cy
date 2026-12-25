-- A borrow of a global that a condition or an argument takes is not kept by the local that the statement
-- declares (N-53 review).
use t 'test'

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

fn cnt(h &H) -> int:
    return h.xs.len()

fn f(c bool):
    d := H{xs: {'d'.repeat(30)}}
    d2 := H{xs: {'e'.repeat(30)}}
    x := if (cnt(&G) > 0) &d else &d2
    G.xs = {'g2'}
    t.eq(x.xs[0], 'd'.repeat(30))
    if cnt(&G) > 0:
        y := if (c) &d else &d2
        G.xs = {'g3'}
        t.eq(y.xs[0], 'd'.repeat(30))
    w, m := &d, (&G).xs.len()
    G.xs = {'g4'}
    t.eq(w.xs.len(), m)

f(true)

--cytest: pass
