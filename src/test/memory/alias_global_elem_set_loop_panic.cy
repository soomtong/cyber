-- A loop that borrows inside an element of a global list panics when the loop sets the whole element (N-52).
type E:
    name str
    tags []str

type H:
    es []E

global G H = H{es: {E{name: 'ge'.repeat(20), tags: {'gt'.repeat(20)}}}}

fn f():
    for G.es[0].tags |&t|:
        print(t.*)
    -- The loop ended: the set is fine.
    G.es[0] = E{name: 'y'.repeat(20), tags: {'yt'.repeat(20)}}
    for G.es[0].tags |&t|:
        G.es[0] = E{name: 'x', tags: {}}
        print(t.*)

f()

--cytest: panic
--panic: Cannot change `G.es[0]` while a call or a loop up the stack borrows `G.es[0].tags`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():17:9 f:
--        G.es[0] = E{name: 'x', tags: {}}
--        ^
--@MainPath():20:1 main:
--f()
--^
