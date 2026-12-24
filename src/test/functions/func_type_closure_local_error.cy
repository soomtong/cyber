-- A local that holds a closure: the error names the `Func` type, not a capture.
n := 3
f := fn(x int) -> int => x + n
var g fn(int) -> int = f

--cytest: error
--CompileError: Expected type `fn(int) -> int`, found `Func[fn(int) -> int]`. A `Func` can hold a closure, which `fn(int) -> int` cannot hold. Use the type `Func[fn(int) -> int]` to hold it.
--
--@MainPath():4:24:
--var g fn(int) -> int = f
--                       ^
--
