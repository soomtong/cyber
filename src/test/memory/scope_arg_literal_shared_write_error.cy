-- A call returns a shared borrow that its `scope` argument, a struct literal, holds. A write through it would free what
-- `s` points to (N-225).
type H:
    xs []str
    n int

type W:
    p &H

fn pw2(n int, scope w W) -> scope &H:
    return w.p

fn f(h &H):
    pw2(1, W{p: h}).xs = {'zz%{3}'}

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():14:5:
--    pw2(1, W{p: h}).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
