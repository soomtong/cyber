-- A `scope` call that borrows the target of a reference that another call returns (`first(href(&w))`): the target
-- can not be read again to check it, so the borrow can not be kept past the call (N-16).
type H:
    xs []str

type W:
    h ^H

fn first(scope hr &^H) -> scope &str:
    return &hr.xs[0]

fn href(scope w &W) -> scope &^H:
    return &w.h

w := W{h: ^H{xs: {'a'.repeat(30)}}}
r := first(href(&w))
print(r.len())

--cytest: error
--CompileError: A `scope` call borrows the target of the reference `href(&w)`, which is read with a call, and the returned borrow is kept after the call. Keep the reference in a local first (`n := ...`), then pass it.
--
--@MainPath():16:12:
--r := first(href(&w))
--           ^~~~~~~~
--
