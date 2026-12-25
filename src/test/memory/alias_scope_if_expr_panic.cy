-- A borrow that a `scope` call returns in a branch of an `if` expression: the local that keeps it checks the place
-- behind the reference (N-16).
type H:
    xs []str

fn (scope &H) first() -> scope &str:
    return &self.xs[0]

fn first_of(scope hr &^H) -> scope &str:
    return &hr.xs[0]

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
c := true
r := if (c) first_of(&h) else h.*.first()
h2.xs = {'zz'}
print(r.len())

--cytest: panic
--panic: Cannot change `h2.xs` while a local borrows `h.*`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():16:1 main:
--h2.xs = {'zz'}
--^
