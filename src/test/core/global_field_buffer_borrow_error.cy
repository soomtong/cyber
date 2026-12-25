-- A field keeps no borrow into a list that a global holds (`w.p = &G.xs[0]`), like a local and a literal
-- (`W{p: &G.xs[0]}`). It read freed memory after `G.xs = {}`.
type H:
    xs []str
    n  int

global G H = H{xs: {'g'.repeat(30)}, n: 1}

type W:
    p &str

fn f():
    loc := []str{'a'.repeat(30)}
    var w W = W{p: &loc[0]}
    w.p = &G.xs[0]
    G.xs = {}
    print(w.p.*)

f()

--cytest: error
--CompileError: `&G.xs[0]` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():15:11:
--    w.p = &G.xs[0]
--          ^~~~~~~~
--
