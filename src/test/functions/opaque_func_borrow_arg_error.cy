-- The exclusive borrow could replace the closure that the function runs (N-219).
fn adder(n int) -> Func[fn(int) -> int]:
    r := ^n
    return fn(x int) -> int => x + r.*

fn apply(f &OpaqueFunc[fn(int) -> int], g &&Func[fn(int) -> int]) -> int:
    g.* = adder(5)
    return f(1)

f := adder(1)
_ = apply(f, &&f)

--cytest: error
--CompileError: Cannot pass an exclusive borrow of `f` together with another argument that borrows `f`.
--
--@MainPath():11:14:
--_ = apply(f, &&f)
--             ^~~
--
