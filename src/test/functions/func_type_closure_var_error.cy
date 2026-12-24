-- A lambda that captures a local is a closure: a function pointer variable can not hold it.
n := 3
var f fn(int) -> int = |x| x + n

--cytest: error
--CompileError: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. The lambda captures `n`, so it is a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
--
--@MainPath():3:24:
--var f fn(int) -> int = |x| x + n
--                       ^~~~~~~~~
--
