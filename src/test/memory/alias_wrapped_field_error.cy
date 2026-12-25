-- A field of a struct literal that is kept in a hidden local can not borrow through a reference that the call would
-- read again (`V{w: W{p: &h.m.*}, s: 'x'}.w`, N-19).
type M:
    xs []str

type H:
    m ^M

type W:
    p &M

type V:
    w W
    s str

fn readw(w W) -> int:
    return w.p.xs.len()

h := ^H{m: ^M{xs: {'a'}}}
print(readw(V{w: W{p: &h.m.*}, s: 'x'}.w))

--cytest: error
--CompileError: `h.m.*` borrows a place behind a reference inside a value of which only a field is passed, so the call cannot check the borrow while it runs. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():20:23:
--print(readw(V{w: W{p: &h.m.*}, s: 'x'}.w))
--                      ^~~~~~
--
