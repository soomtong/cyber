-- The `hash` of a map key runs after the borrow was made and before the call that marks it.
type H:
    xs []str
global g ^H = ^H{xs: {'v%{1}'}}
type K:
    k int
fn (&K) hash() -> int:
    g.xs = {}
    return self.k
fn two(a &str, n int):
    print(a.*)
m := Map[K, int]{}
h := g
two(&h.xs.span()[0], if (m[K{k: 1}] > 3) 1 else 2)

--cytest: error
--CompileError: A value borrows `h.xs` behind a reference, but a later index or argument could change the place before the borrow is used. Compute that index or argument in a statement before this one.
--
--@MainPath():14:6:
--two(&h.xs.span()[0], if (m[K{k: 1}] > 3) 1 else 2)
--     ^~~~
--