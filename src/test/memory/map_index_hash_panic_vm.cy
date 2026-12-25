use t 'test'
use cy

-- A panic in the `hash` of a key while a map looks for an entry leaves no borrow mark to the next eval of the VM
-- (N-142): `g.m[k(1)].xs.append(grow())` panicked there.
src := """
type K:
    id int
global armed int = 0
type V:
    n  int
    xs []int
type H:
    with NoCopy
    m Map[K, V]
global g H = {m: {}}
fn (&K) hash() -> int:
    if armed == 1:
        panic('boom')
    return self.id
fn k(id int) -> K:
    return K{id: id}
fn v(n int) -> V:
    return V{n: n, xs: {n}}
fn grow() -> int:
    for 10..40 |i|:
        g.m[k(i)] = v(i)
    return g.m.size()
g.m[k(1)] = v(1)
g.m[k(1)].xs.append(grow())
"""
vm := cy.VM()
_ = vm.eval(src + "armed = 1\ng.m[k(1)].n = 3\n")
t.eq(vm.panic_summary().contains('panic: boom'), true)
_ = vm.eval(src + "panic('last')\n")
t.eq(vm.panic_summary().contains('panic: last'), true)

--cytest: pass
