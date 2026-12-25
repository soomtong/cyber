-- The implicit copy of an option runs the `@copy` of the program for its payload.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type C:
    s str
fn (&C) @copy() -> C:
    g.xs = {}
    return C{s: self.s}
type W:
    c ?C
    n int
fn two(a &str, n int):
    print(a.*)
w := W{c: C{s: 'z'}, n: 2}
two(&g.xs.span()[0], if (W{c: w.c, n: 5}.n > 3) 1 else 2)

--cytest: error
--CompileError: A value borrows `g.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():16:6:
--two(&g.xs.span()[0], if (W{c: w.c, n: 5}.n > 3) 1 else 2)
--     ^~~~
--