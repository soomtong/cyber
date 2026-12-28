-- Like `scope_arg_literal_shared_write_error`, with the shared borrow given as an option (N-225).
type H:
    xs []str
    n int

fn po(n int, scope w ?&H) -> scope &H:
    return w.?

fn f(h &H):
    po(1, h).xs = {'zz%{3}'}

h := H{xs: {'aa%{1}', 'bb%{2}'}, n: 1}
s := &h.xs[0]
f(&h)
print(s.*)

--cytest: error
--CompileError: Cannot replace a managed value through a shared borrow. Declare the borrow as `&&T`.
--
--@MainPath():10:5:
--    po(1, h).xs = {'zz%{3}'}
--    ^~~~~~~~~~~~~~~~~~~~~~~~
--
