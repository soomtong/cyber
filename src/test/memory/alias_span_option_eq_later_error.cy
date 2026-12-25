-- The `==` of two options runs the `==` of the program for their payload.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type U:
    k int
fn (&U) `==`(o U) -> bool:
    g.xs = {}
    return self.k == o.k
fn two(a &str, n int):
    print(a.*)
a := ?U(U{k: 1})
b := ?U(U{k: 1})
two(&g.xs.span()[0], if (a == b) 1 else 2)

--cytest: error
--CompileError: A value borrows `g.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():14:6:
--two(&g.xs.span()[0], if (a == b) 1 else 2)
--     ^~~~
--