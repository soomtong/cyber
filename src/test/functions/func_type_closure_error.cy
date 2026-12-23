b := ^123
a := fn(a int) -> int:
    return a + b.*

type Fn1 = fn(int) -> int
func := as[Fn1] a

--cytest: error
--CompileError: Cannot cast `Func[fn(int) -> int]` to `fn(int) -> int`. A `Func` can hold a closure, which `fn(int) -> int` can not hold. Use the type `Func[fn(int) -> int]` to hold it.
--
--@MainPath():6:17:
--func := as[Fn1] a
--                ^
--