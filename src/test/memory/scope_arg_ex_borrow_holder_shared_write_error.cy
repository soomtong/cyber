-- The `scope` argument is an exclusive borrow of a struct holding a shared borrow, passed on as it is (N-225).
type H:
    xs []str
    n int
type W:
    p &H
fn pq(n int, scope w &&W) -> scope &H:
    return w.p
fn g(ww &&W):
    pq(1, ww).xs = {'zz%{3}'}
fn f(h &H):
    ww := W{p: h}
    g(&&ww)
h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():10:5:
--    pq(1, ww).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~
--
