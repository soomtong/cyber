-- A borrow inside a struct argument is taken before the arguments after it, unlike a `&p` argument by itself (N-16).
type H:
    xs []str

type P:
    p &str
    k int

fn grow(n ^H) -> int:
    n.xs = {'zz'}
    return 0

fn takep(w P, k int) -> int:
    return w.p.len() + k

h := ^H{xs: {'a'.repeat(30)}}
h2 := h
print(takep(P{p: &h.xs[0], k: 1}, grow(h2)))

--cytest: error
--CompileError: An argument borrows `h.xs[0]` behind a reference, but a later argument of this call could change the place before the call gets the borrow. Compute that argument in a statement before this one.
--
--@MainPath():18:18:
--print(takep(P{p: &h.xs[0], k: 1}, grow(h2)))
--                 ^~~~~~~~
--
