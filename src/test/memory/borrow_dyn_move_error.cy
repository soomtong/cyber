-- A `&Dyn[T]` borrows what the `&T` borrows: the owner can not move while it is alive.
type Named trait:
    fn name() -> str
type P:
    with Named
    n str
fn (&P) name() -> str:
    return self.n
fn drop(p P):
    pass
fn f():
    p := P{n='nm' + str(1)}
    var dp &Dyn[Named] = &p
    drop(move p)
    print(dp.name())
f()

--cytest: error
--CompileError: Cannot move `p`. There is an active borrow to it.
--
--@MainPath():14:15:
--    drop(move p)
--              ^
--
