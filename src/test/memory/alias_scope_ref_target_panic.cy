-- A `scope` function that borrows `&^H` can return a borrow of a place behind that reference. A local that keeps the
-- result keeps the target of the reference checked (N-12).
type H:
    xs []str

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
r := first(&h)
h2.xs = {'zz'}
print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:1 main:
--h2.xs = {'zz'}
--^
