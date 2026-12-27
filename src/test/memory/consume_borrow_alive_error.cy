use meta
type Res:
    s str
fn (&&Res) @deinit():
    pass
fn f() -> int:
    r := Res{s: 'a' + 'b'}
    s := &r.s
    meta.consume(r)
    return s.len()
_ = f()

--cytest: error
--CompileError: Cannot move `r` while a borrow of it is alive.
--
--@MainPath():9:18:
--    meta.consume(r)
--                 ^
--
