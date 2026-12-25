-- An element read through a branch value that borrows a global's list can not be passed to a function of the program (N-50).
type E:
    name str
    tags []str

type H:
    xs []str
    es []E

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn (scope &H) elems() -> scope [&]E:
    return self.es.span()

fn mk() -> ^H:
    return ^H{xs: {'a'.repeat(30), 'b'.repeat(30)}, es: {E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}}}

global G H = H{xs: {'g'.repeat(30), 'k'.repeat(30)}, es: {E{name: 'ge'.repeat(20), tags: {'gt'.repeat(20)}}}}

fn take(r &str):
    G.xs = {}
    print(r.*)

fn pick(c bool):
    take(&(if (c) &G.xs else &G.xs)[0])

pick(true)

--cytest: error
--CompileError: `&(if (c) &G.xs else &G.xs)[0]` takes a borrow into a list or a map of a global from an `if` or `switch` expression, `?else` or a call such as `G.get_or_put(k, v)`. The function that it is passed to can change the global and move what the borrow points to. Pass the place itself (`&G.xs[0]`, `&G[k]`), or copy the value.
--
--@MainPath():26:10:
--    take(&(if (c) &G.xs else &G.xs)[0])
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
