-- The borrow that a `scope` call returns, kept in a local, records the borrowed argument.
fn first(scope xs &[]str) -> scope &str:
    return &xs[0]

type H:
    xs []str

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
f := first(&h.xs)
h2.xs = {}
print(f.*)

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h.xs`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():11:1 main:
--h2.xs = {}
--^
