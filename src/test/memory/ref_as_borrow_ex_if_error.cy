-- The exclusive borrow is found in the result of an `if` expression too (N-216).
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
q := mk('q')
_ = show(r, if (q.s.len() == 2) View{p: &&r} else View{p: &&q})

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `r` together with another argument that borrows `r`.
--
--@MainPath():17:13:
--_ = show(r, if (q.s.len() == 2) View{p: &&r} else View{p: &&q})
--            ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
