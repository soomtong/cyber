-- The `scope` argument is a call that returns a struct holding a shared borrow (N-225).
type H:
    xs []str
    n int
type W:
    p &H
fn mk(scope h &H) -> scope W:
    return W{p: h}
fn pw2(n int, scope w W) -> scope &H:
    return w.p
fn f(h &H):
    pw2(1, mk(h)).xs = {'zz%{3}'}
h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():12:5:
--    pw2(1, mk(h)).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
