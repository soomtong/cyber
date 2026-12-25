-- The elements of a span that a call returns are behind a shared borrow too (N-55).
type E:
    name str
    tags []str

fn mkE() -> E:
    return E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}

type H:
    es []E

global G H = H{es: {mkE()}}

fn tk(r &str):
    G.es.span()[0] = E{name: 'x', tags: {}}
    print(r.*)

tk(&G.es[0].tags[0])

--cytest: error
--CompileError: Cannot replace a managed value through a span `[&]T`, which is a shared borrow of its elements. Take the slice as `&&[]T`.
--
--@MainPath():15:5:
--    G.es.span()[0] = E{name: 'x', tags: {}}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
