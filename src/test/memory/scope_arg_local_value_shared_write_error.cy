-- Like `scope_arg_literal_shared_write_error`, with the struct in a local variable. Its type tells that the borrow it
-- holds is shared (N-225).
type H:
    xs []str
    n int

type W:
    p &H

fn pw2(n int, scope w W) -> scope &H:
    return w.p

fn f(h &H):
    w := W{p: h}
    pw2(1, w).xs = {'zz%{3}'}

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():15:5:
--    pw2(1, w).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~~
--
