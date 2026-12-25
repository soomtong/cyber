-- An element of the span that a `scope` call returns, kept in a local, records what the call borrows (N-43).
type H:
    xs []str

fn (scope &H) items() -> scope [&]str:
    return self.xs.span()

fn elem(hh ^H, h2 ^H):
    r := &hh.items()[0]
    h2.xs = {'zz'}
    print(r.*)

h := ^H{xs: {'a'.repeat(30)}}
elem(h, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():10:5 elem:
--    h2.xs = {'zz'}
--    ^
--@MainPath():14:1 main:
--elem(h, h)
--^
