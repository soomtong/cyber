-- The value of an `if` expression whose branches borrow behind a reference, given as a borrow receiver, can not
-- be checked while the call runs (N-20).
type M:
    xs []str

global G ^M = ^M{xs={'a'.repeat(30)}}

fn grow() -> int:
    G.xs = {'zz'}
    return 0

fn usem(n &M) -> int:
    s := &n.xs[0]
    k := grow()
    return s.len() + k

type W:
    p &M

fn (&W) first() -> int:
    return usem(self.p)

m := G
c := true
print((if (c) W{p=&m.*} else W{p=&m.*}).first())

--cytest: error
--CompileError: An argument borrows `m.*` behind a reference through the value of an `if` or `switch` expression, `?else` or `!else`, which this call can not check while it runs. Keep the value in a local first (`w := ...`), then pass it.
--
--@MainPath():25:8:
--print((if (c) W{p=&m.*} else W{p=&m.*}).first())
--       ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
