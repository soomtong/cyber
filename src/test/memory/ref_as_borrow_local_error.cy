-- A `^T` in a `&T` variable is borrowed as long as the variable is used, like `&r.*` (N-216).
type R:
    s str

fn mk(s str) -> ^R:
    return ^R{s: s.concat('!')}

fn main():
    r := mk('old')
    var o &R = r
    r = mk('new')
    print(o.s)

--cytest: error
--CompileError: This needs exclusive access to `r`, but another borrow of it is alive.
--
--@MainPath():11:5:
--    r = mk('new')
--    ^~~~~~~~~~~~~
--
