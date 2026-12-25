-- `str(x)` runs the `text` of the program.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type D:
    with Display
    k int
fn (&D) text() -> str:
    g.xs = {}
    return 'd'
fn two(a &str, n int):
    print(a.*)
two(&g.xs.span()[0], if (str(D{k: 1}).len() > 3) 1 else 2)

--cytest: error
--CompileError: A value borrows `g.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():13:6:
--two(&g.xs.span()[0], if (str(D{k: 1}).len() > 3) 1 else 2)
--     ^~~~
--