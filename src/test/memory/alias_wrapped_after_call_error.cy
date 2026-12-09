-- A borrow in a value argument whose reference is read before a call that comes first in the value
-- (`W2{k=swap(), p=&h.m.*}`) is rejected: marking it reads the reference before that call.
type M:
    xs []str

type H:
    m ^M

global GH ^H = ^H{m=^M{xs={'c'.repeat(33)}}}

type W2:
    k int
    p &M

fn swap() -> int:
    GH.m = ^M{xs={'b'.repeat(40)}}
    return 0

fn two(w W2) -> int:
    return w.p.xs[0].len() + w.k

h := GH
print(two(W2{k=swap(), p=&h.m.*}))

--cytest: error
--CompileError: `h.m.*` borrows a place behind a reference inside a value argument, after a call in that value that could change the reference. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():23:26:
--print(two(W2{k=swap(), p=&h.m.*}))
--                         ^~~~~~
--
