-- The map takes the key by value, so the mark of the call can not read the reference `g.m[s]` again.
type N:
    xs []str
type H:
    m Map[str, ^N]
global g ^H = ^H{m: Map[str, ^N]{}}
fn one(a &str):
    print(a.*)
s := 'a%{1}'
g.m['a1'] = ^N{xs: {'v'}}
one(&g.m[s].xs.span()[0])

--cytest: error
--CompileError: `g.m[s].xs.span()[0]` borrows a place behind a reference that is read with a call, a computed index or a map key, so the borrow cannot be checked while it is used. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():11:5:
--one(&g.m[s].xs.span()[0])
--    ^~~~~~~~~~~~~~~~~~~~
--