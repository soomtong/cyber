global G Map[str, int] = {}
fn f():
    G['a'] = 1
    r := &G['a']
    print(r.*)
f()

--cytest: error
--CompileError: `&G['a']` borrows into a list or a map that a global holds, and a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():4:10:
--    r := &G['a']
--         ^~~~~~~
--
