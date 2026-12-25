-- A branch value that borrows into a list that a global holds can not be passed to a function of the program (N-47).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick(c bool):
    take(if (c) &G.xs[0] else &G.xs[1])

pick(true)

--cytest: error
--CompileError: `if (c) &G.xs[0] else &G.xs[1]` takes a borrow into a list or a map of a global from an `if` or `switch` expression, `?else` or a call such as `G.get_or_put(k, v)`. The function that it is passed to can change the global and move what the borrow points to. Pass the place itself (`&G.xs[0]`, `&G[k]`), or copy the value.
--
--@MainPath():18:10:
--    take(if (c) &G.xs[0] else &G.xs[1])
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
