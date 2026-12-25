-- The capture of `if (...) |r|` that borrows a place behind a reference checks the place until the body ends
-- (N-16).
type H:
    xs []str

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
if (?&str(&h.xs[0])) |r|:
    h2.xs = {'zz'}
    print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h.xs[0]`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():9:5 main:
--    h2.xs = {'zz'}
--    ^
