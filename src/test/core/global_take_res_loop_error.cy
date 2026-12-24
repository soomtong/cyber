-- A loop over the result of a call that took a global map is an error (N-49).
global M Map[str, []str] = {}

fn each():
    for M.get_or_put('a', {'x'.repeat(30)}) |it|:
        M = {}
        print(it)

each()

--cytest: error
--CompileError: `M.get_or_put('a', {'x'.repeat(30)})` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():5:9:
--    for M.get_or_put('a', {'x'.repeat(30)}) |it|:
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
