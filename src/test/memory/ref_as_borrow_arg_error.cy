-- A `^T` that is given for a `&T` parameter is a borrow of the variable, like `&r.*` (N-216).
type R:
    s str

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn show(o &R, w &&^R) -> str:
    w.* = mk('new')
    return o.s

r := mk('old')
_ = show(r, &&r)

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `r` together with another argument that borrows `r`.
--
--@MainPath():13:13:
--_ = show(r, &&r)
--            ^~~
--
