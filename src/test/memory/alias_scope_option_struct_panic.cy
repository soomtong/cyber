-- A struct that holds a borrow from a `scope` call, converted to an option and kept in a local, records what the
-- call borrows (N-43).
type H:
    xs []str

type W:
    p &str

fn (scope &H) fst() -> scope &str:
    return &self.xs[0]

fn wrap(hh ^H, h2 ^H):
    o := ?W(W{p: hh.fst()})
    h2.xs = {'zz'}
    print(o.?.p.*)

h := ^H{xs: {'a'.repeat(30)}}
wrap(h, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():14:5 wrap:
--    h2.xs = {'zz'}
--    ^
--@MainPath():18:1 main:
--wrap(h, h)
--^
