-- The capture of an option that a `scope` call returns (`if (opt_of(&h)) |r|`) checks the target of the reference
-- until the body ends (N-16).
type H:
    xs []str

fn opt_of(scope hr &^H) -> scope ?&str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
if (opt_of(&h)) |r|:
    h2.xs = {'zz'}
    print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:5 main:
--    h2.xs = {'zz'}
--    ^
