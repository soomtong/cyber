-- A field of the value of an `if` expression whose branches borrow behind a reference can not be checked while
-- the call runs (N-20).
type M:
    xs []str

global G ^M = ^M{xs: {'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

fn usem(n &M) -> int:
    s := &n.xs[0]
    k := grow()
    return s.len() + k

type W:
    p &M

m := G
c := true
print(usem((if (c) W{p: &m.*} else W{p: &m.*}).p))

--cytest: error
--CompileError: An argument borrows `m.*` behind a reference through an `if` or `switch` expression, `?else` or `!else`. The call cannot check such a borrow while it runs. Keep the value in a local first (`w := ...`), then pass it.
--
--@MainPath():22:13:
--print(usem((if (c) W{p: &m.*} else W{p: &m.*}).p))
--            ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
