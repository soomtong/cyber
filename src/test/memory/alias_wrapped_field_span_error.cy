-- A span that a builtin `scope` method lends inside a struct literal kept in a hidden local
-- (`VS{sp=h.m.xs.span(), s=...}.sp`) can not be checked while the call runs: a compile error, not a crash of the
-- compiler (N-19).
type M:
    xs []str

type H:
    m ^M

type VS:
    sp [&]str
    s str

fn total(sp [&]str) -> int:
    return sp.len()

h := ^H{m=^M{xs={'a'}}}
print(total(VS{sp=h.m.xs.span(), s='x'.repeat(3)}.sp))

--cytest: error
--CompileError: `h.m.xs` borrows a place behind a reference inside a value whose field is passed, and the call can not check it while it runs. Keep the reference in a local first (`n := ...`), then borrow through it.
--
--@MainPath():18:19:
--print(total(VS{sp=h.m.xs.span(), s='x'.repeat(3)}.sp))
--                  ^~~~~~
--
