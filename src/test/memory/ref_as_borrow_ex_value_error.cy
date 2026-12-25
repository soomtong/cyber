-- A value that is made from an exclusive borrow gives the function the same access as the borrow (N-216).
type R:
    s str

type View:
    p &&^R

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn show(o &R, v View) -> str:
    v.p.* = mk('new')
    return o.s

r := mk('old')
_ = show(r, View{p: &&r})

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `r` together with another argument that borrows `r`.
--
--@MainPath():16:13:
--_ = show(r, View{p: &&r})
--            ^~~~~~~~~~~~
--
