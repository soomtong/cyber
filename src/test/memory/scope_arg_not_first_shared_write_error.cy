-- A call returns a shared borrow of its `scope` argument, which is not the first one. A write through it would free what
-- `s` points to (N-190).
type H:
    xs []str
    n int

fn pick2(n int, scope h &H) -> scope &H:
    return h

fn f(h &H):
    pick2(1, h).xs = {'zz%{3}'}

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():11:5:
--    pick2(1, h).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
