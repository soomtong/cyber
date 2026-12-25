-- The payload of an option is in the object that holds the option, so a later argument can free it.
type T:
    xs []str
type H:
    o ?T
global g ^H = ^H{o: T{xs: {'v%{1}'}}}
fn change() -> int:
    g.o = none
    return 1
fn two(a &str, n int):
    print(a.*)
two(&g.o.?.xs.span()[0], change())

--cytest: error
--CompileError: A value borrows `g.o.?.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():12:6:
--two(&g.o.?.xs.span()[0], change())
--     ^~~~~~~~
--