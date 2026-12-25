-- A local keeps what `via(&j.n)` returns, a borrow of the target of `j.n`. A change of the target through another name
-- panics (N-180).
type N:
    xs []str
type J:
    n ^N
fn via(scope n &^N) -> scope &str:
    return &n.xs[0]
j := ^J{n: ^N{xs: {'v%{1}'.repeat(9)}}}
j2 := j
r := via(&j.n)
j2.n.xs = {}
print(r.*)

--cytest: panic
--panic: Cannot change `j2.n.xs` while a local borrows `j.n`, which shares its memory, because the borrow would point to freed memory. Change it after the last use of that local.
--
--[trace]
--@MainPath():12:1 main:
--j2.n.xs = {}
--^
