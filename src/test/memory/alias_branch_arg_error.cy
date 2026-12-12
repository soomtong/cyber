-- The value of an `if` expression whose branches borrow places behind a reference can not be checked while the call
-- that takes it runs.
type M:
    xs []str

global G ^M = ^M{xs={'a'.repeat(30)}}

type W:
    p &M

fn usew(w W) -> int:
    return w.p.xs[0].len()

m := G
c := true
print(usew(if (c) W{p=&m.*} else W{p=m}))

--cytest: error
--CompileError: An argument borrows `m.*` behind a reference through the value of an `if` or `switch` expression, `?else` or `!else`, which this call can not check while it runs. Keep the value in a local first (`w := ...`), then pass it.
--
--@MainPath():16:12:
--print(usew(if (c) W{p=&m.*} else W{p=m}))
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
