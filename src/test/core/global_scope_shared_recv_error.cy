-- A `&W` method can store its `scope` argument in a borrow field (`self.p = s`), so a borrow into a list that a
-- global holds is rejected for it as for `&&W` (N-58 review).
type H:
    xs []str

global G H = H{xs: {'g'.repeat(30)}}

type W:
    p &str

fn (&W) set(scope s &str):
    self.p = s

fn f():
    x := 'x'.repeat(30)
    var w W = W{p: &x}
    w.set(&G.xs[0])
    G.xs = {}
    print(w.p.*)

f()

--cytest: error
--CompileError: `&G.xs[0]` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():17:11:
--    w.set(&G.xs[0])
--          ^~~~~~~~
--
