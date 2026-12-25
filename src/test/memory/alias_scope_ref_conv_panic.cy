-- A `scope` call that takes a reference as a borrow (`first(m)` for `scope n &M`) borrows its target: a local that
-- keeps the result keeps it checked.
type M:
    xs []str

fn first(scope n &M) -> scope &str:
    return &n.xs[0]

m := ^M{xs: {'a'.repeat(30)}}
h2 := m
r := first(m)
h2.xs = {'zz'}
print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `m`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:1 main:
--h2.xs = {'zz'}
--^
