-- `h.first()` lends the target of `h ^H` to a `scope` method. A local that keeps the result keeps that target checked,
-- like `h.*.first()` (N-11).
type H:
    xs []str

fn (scope &H) first() -> scope &str:
    return &self.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r := h.first()
h2.xs = {'zz'}
print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:1 main:
--h2.xs = {'zz'}
--^
