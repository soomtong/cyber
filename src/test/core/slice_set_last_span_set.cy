-- `set_last` writes managed elements and elements that hold a case through the checked element path. It was a compile
-- error for `[]str` ('Cannot replace a managed value through a shared borrow'). `Span.set` writes elements that hold
-- a case through the same path.
use test

type C enum:
    case f fn() -> int
    case n int

fn one() -> int:
    return 1

type P:
    cb ?fn() -> int
    k int

fn ini(cs [&]str):
    cs.init('q')

fn ini_tail(cs [&]str):
    ini(cs[1..])

fn main():
    xs := []str{'a', 'b'}
    xs.set_last('c')
    test.eq('c', xs[1])
    cs := []C{C.n(1), C.f(one)}
    cs.set_last(C.n(2))
    cs.span().set(C.n(3))
    switch cs[1]:
        case .n |n|: test.eq(3, n)
        else: test.fail()
    ps := []?Ptr[int]{none, none}
    ps.set_last(none)
    test.eq(2, ps.len())
    -- A span local writes the elements that it reads: its own hold marks none of them.
    s := cs.span()
    s.set(C.n(4))
    s.set(cs)
    s.reverse()
    ws := []str{'a', 'b'}
    w := ws.span()
    w.init('q')
    test.eq('q', ws[1])
    -- A span of the elements given to a call marks none of them, so the callee can write through it.
    ts := []str{'a', 'b', 'c'}
    ini_tail(ts)
    test.eq('a,q,q', ts.join(','))
    -- A write of an element in a loop over a copy of it: a borrow into an element that owns no memory is marked where
    -- it is taken.
    hs := []P{P{cb: one, k: 1}}
    for hs |i, h|:
        hs[i].cb = none
        hs[i] = P{cb: none, k: h.k + 1}
    test.eq(2, hs[0].k)

--cytest: pass
