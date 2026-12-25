-- An element of a list behind a reference (`p[0]` of `p ^[]E`) is marked in the list that the reference points
-- to, as `p.*[0]` is (N-54).
type E:
    name str
    tags []str

fn mkE() -> E:
    return E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}

fn tk(r &str, p ^[]E):
    p[0] = E{name: 'x', tags: {}}
    print(r.*)

fn f():
    p := ^[]E{mkE()}
    tk(&p[0].tags[0], p)

f()

--cytest: panic
--panic: Cannot change `p[0]` while a call or a loop up the stack borrows `p[0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after that call or loop ends.
--
--[trace]
--@MainPath():11:5 tk:
--    p[0] = E{name: 'x', tags: {}}
--    ^
--@MainPath():16:5 f:
--    tk(&p[0].tags[0], p)
--    ^
--@MainPath():18:1 main:
--f()
--^
