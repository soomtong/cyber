-- A local that borrows inside an element of a list behind a reference marks the list (N-54).
type E:
    name str
    tags []str

fn mkE() -> E:
    return E{name: 'n'.repeat(30), tags: {'t'.repeat(30)}}

fn f():
    p := ^[]E{mkE()}
    q := p
    r := &p[0].tags[0]
    print(r.*)
    -- `r` is done: the change is fine.
    q[0] = mkE()
    r2 := &p[0].tags[0]
    q[0] = E{name: 'x', tags: {}}
    print(r2.*)

f()

--cytest: panic
--panic: Cannot change `q[0]` while a local borrows `p[0].tags[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():17:5 f:
--    q[0] = E{name: 'x', tags: {}}
--    ^
--@MainPath():20:1 main:
--f()
--^
