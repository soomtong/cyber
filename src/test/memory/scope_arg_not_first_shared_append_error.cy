-- `pick2(1, h).xs.append(...)` takes the list exclusively through a shared borrow (N-190).
type H:
    xs []str
    n int

fn pick2(n int, scope h &H) -> scope &H:
    return h

fn f(h &H):
    pick2(1, h).xs.append('zz')

h := H{xs: {'aa%{1}'}, n: 1}
f(&h)
print(h.xs.len())

--cytest: error
--CompileError: Cannot borrow exclusively through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():10:5:
--    pick2(1, h).xs.append('zz')
--    ^~~~~~~~~~~~~~
--
