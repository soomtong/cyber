-- A borrow that a `scope` call returns, converted to an option and kept in a local, records what the call borrows
-- (N-43).
type H:
    xs []str

fn (scope &H) fst() -> scope &str:
    return &self.xs[0]

fn conv(hh ^H, h2 ^H):
    o := ?&str(hh.fst())
    h2.xs = {'zz'}
    print(o.?.*)

h := ^H{xs: {'a'.repeat(30)}}
conv(h, h)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `hh`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:5 conv:
--    h2.xs = {'zz'}
--    ^
--@MainPath():15:1 main:
--conv(h, h)
--^
