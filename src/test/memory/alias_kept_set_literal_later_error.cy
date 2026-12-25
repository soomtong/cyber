-- A set literal runs the `hash` of its values after the borrow that a local keeps.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type K:
    k int
fn (&K) hash() -> int:
    g.xs = {}
    return self.k
h := g
p, n := &h.xs[0], Set[K]{K{k: 1}}
print(p.*)

--cytest: error
--CompileError: `h.xs[0]` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():11:9:
--p, n := &h.xs[0], Set[K]{K{k: 1}}
--        ^~~~~~~~
--