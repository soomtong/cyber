-- The result of a call that took a global map can not be passed to a function of the program (N-47).
global M Map[str, []str] = {}

fn take(r &&[]str):
    M = {}
    print(r.len())

fn add():
    take(M.get_or_put('a', {'x'.repeat(30)}))

add()

--cytest: error
--CompileError: `M.get_or_put('a', {'x'.repeat(30)})` takes a borrow into a list or a map of a global from an `if` or `switch` expression, `?else` or a call such as `G.get_or_put(k, v)`. The function that it is passed to can change the global and move what the borrow points to. Pass the place itself (`&G.xs[0]`, `&G[k]`), or copy the value.
--
--@MainPath():9:10:
--    take(M.get_or_put('a', {'x'.repeat(30)}))
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
