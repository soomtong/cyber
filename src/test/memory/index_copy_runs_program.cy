-- `@index` of `[&const]U` returns a copy, and the `@copy` of `U` replaces the global list. The index is then not a
-- pure call: the value is read before the place of the assignment is found.
use test

type U:
    v int
type W:
    pad int
    u U
global hits int = 0
global gs []W = {W{pad: 1, u: U{v: 1}}, W{pad: 2, u: U{v: 2}}}
fn (&U) @copy() -> U:
    hits += 1
    if hits == 1:
        gs = []W(1000, W{pad: 7, u: U{v: 7}})
    return U{v: self.v}
fn t(cs [&const]U):
    gs[1].u = cs[0]
    test.eq(5, gs[1].u.v)
    test.eq(1000, gs.len())
src := {U{v: 5}}
t(src.span().const_span())

--cytest: pass
