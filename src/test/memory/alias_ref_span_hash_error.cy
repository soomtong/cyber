-- Reading the reference again would run `hash` a second time, after the span was made and before the mark.
type N:
    xs []str
type K:
    k int
fn (&K) hash() -> int: return self.k
global gm Map[K, ^N] = Map[K, ^N]{}
fn one(a &str):
    print(a.*)
k := K{k: 1}
gm[k] = ^N{xs: {'v'}}
one(&gm[k].xs.span()[0])

--cytest: error
--CompileError: `gm[k].xs.span()[0]` borrows a place behind a reference that is read with a call, a computed index or a map key, so the borrow cannot be checked while it is used. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():12:5:
--one(&gm[k].xs.span()[0])
--    ^~~~~~~~~~~~~~~~~~~
--