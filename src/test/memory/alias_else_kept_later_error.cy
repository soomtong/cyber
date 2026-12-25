-- The option of `?else` kept a borrow in a local, so the default runs after that borrow (N-16).
type H:
    xs []str

type B:
    p &str

fn grow(n ^H) -> int:
    n.xs = {'zz'}
    return 0

fn set(dst &&B, scope p &str) -> ?int:
    dst.p = p
    return none

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
x := 'local'
b := B{p: &x}
k := set(&&b, &h.xs[0]) ?else grow(h2)
print(b.p.len() + k)

--cytest: error
--CompileError: `h.xs[0]` borrows a place behind a reference, but a later call or change in this statement could change the place before the local that keeps the borrow is checked. Take the borrow in a statement of its own, or after that call.
--
--@MainPath():20:15:
--k := set(&&b, &h.xs[0]) ?else grow(h2)
--              ^~~~~~~~
--
