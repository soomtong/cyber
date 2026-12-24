-- An `@init` of the program runs after the borrow was made and before the call that marks it.
type H:
    xs []str
global g ^H = ^H{xs={'v%{1}'}}
type C:
    k int
fn C :: @init(n int) -> C:
    g.xs = {}
    return C{k=n}
fn two(a &str, n int):
    print(a.*)
two(&g.xs.span()[0], if (C(5).k > 3) 1 else 2)

--cytest: error
--CompileError: A value borrows `g.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():12:6:
--two(&g.xs.span()[0], if (C(5).k > 3) 1 else 2)
--     ^~~~
--