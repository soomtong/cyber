global G Map[str, int] = {}
fn f():
    r := G.get_or_put('a', 0)
    r.* += 1
f()

--cytest: error
--CompileError: `G.get_or_put('a', 0)` borrows into a list or a map that a global holds, and a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():3:10:
--    r := G.get_or_put('a', 0)
--         ^~~~~~~~~~~~~~~~~~~~
--
