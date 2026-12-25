-- Setting a whole element of a global list checks the marks of the list: a call up the stack borrows inside the old
-- element (N-52).
type E:
    name str
    tags []str

global G []E = {E{name: 'ge'.repeat(20), tags: {'gt'.repeat(20)}}}

fn tk(r &str):
    G[0] = E{name: 'x', tags: {}}
    print(r.*)

fn f():
    -- No call borrows `G` here: the set is fine.
    G[0] = E{name: 'y'.repeat(20), tags: {'yt'.repeat(20)}}
    tk(&G[0].tags[0])

f()

--cytest: panic
--panic: Cannot change `G[0]` while a call or a loop up the stack borrows `G[0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():10:5 tk:
--    G[0] = E{name: 'x', tags: {}}
--    ^
--@MainPath():16:5 f:
--    tk(&G[0].tags[0])
--    ^
--@MainPath():18:1 main:
--f()
--^
