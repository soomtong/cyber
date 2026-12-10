-- A borrow field read out of a struct literal after a field that calls code of the program
-- (`W2{k=swap(), p=&h.m.*}.p`) is rejected like the whole literal (N-19).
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

fn rdm(n &M) -> int:
    return n.xs[0].len()

h := GH
print(rdm(W2{k=swap(), p=&h.m.*}.p))

--cytest: error
--CompileError: `h.m.*` borrows a place behind a reference inside a value argument, after a call in that value that could change the reference. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():23:26:
--print(rdm(W2{k=swap(), p=&h.m.*}.p))
--                         ^~~~~~
--
