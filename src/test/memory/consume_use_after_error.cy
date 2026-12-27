use meta
type Res:
    s str
fn (&&Res) @deinit():
    pass
fn f() -> int:
    r := Res{s: 'a' + 'b'}
    meta.consume(r)
    return r.s.len()
_ = f()

--cytest: error
--CompileError: `r` was moved at 8:18. Borrow it with `&r` or clone it to use it here.
--
--@MainPath():9:12:
--    return r.s.len()
--           ^
--
