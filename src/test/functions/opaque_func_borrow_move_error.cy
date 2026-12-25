-- A capture that is lent as a `&OpaqueFunc` cannot be moved away (N-219).
fn adder(n int) -> Func[fn(int) -> int]:
    r := ^n
    return fn(x int) -> int => x + r.*

if ?Func[fn(int) -> int](adder(1)) |f|:
    var o &OpaqueFunc[fn(int) -> int] = f
    g := move f
    _ = o(1)

--cytest: error
--CompileError: Cannot move `f` while a borrow of it is alive.
--
--@MainPath():8:15:
--    g := move f
--              ^
--
