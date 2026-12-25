-- A branch value of an option that borrows a global place, unwrapped in an argument (N-53).
type H:
    xs []str

type WH:
    p &H

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick(c bool):
    take(&(if (c) ?&H(&G) else none).?.xs[0])

pick(true)

--cytest: error
--CompileError: `&(if (c) ?&H(&G) else none).?.xs[0]` takes a borrow into a list or a map of a global from an `if` or `switch` expression, `?else` or a call such as `G.get_or_put(k, v)`. The function that it is passed to can change the global and move what the borrow points to. Pass the place itself (`&G.xs[0]`, `&G[k]`), or copy the value.
--
--@MainPath():15:10:
--    take(&(if (c) ?&H(&G) else none).?.xs[0])
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
