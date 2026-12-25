-- An element of a branch value of a global's `scope` call can not be kept in a local (N-50).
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

fn pick(c bool):
    r := &(if (c) G.items() else G.items())[0]
    G.xs = {}
    print(r.*)

pick(true)

--cytest: error
--CompileError: `&(if (c) G.items() else G.items())[0]` borrows into a list or a map that a global holds, but a call can change the global and move what the borrow points to. Use the borrow in the statement that takes it (`G[k] += v`, `G.get_or_put(k, v).* += 1`), or copy the value.
--
--@MainPath():22:10:
--    r := &(if (c) G.items() else G.items())[0]
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
