-- A `scope` result borrows what its `scope` argument borrows also when that is not the first parameter:
-- `pick2(1, &G.xs[0])` into a list that a global holds is rejected like `pick(&G.xs[0], 1)` (N-58 review).
type H:
    xs []str

global G H = H{xs: {'g'.repeat(30)}}

fn pick2(n int, scope a &str) -> scope &str:
    return a

fn f():
    r := pick2(1, &G.xs[0])
    G.xs = {}
    print(r.*)

f()

--cytest: error
--CompileError: `pick2(1, &G.xs[0])` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():12:10:
--    r := pick2(1, &G.xs[0])
--         ^~~~~~~~~~~~~~~~~~
--
