fn apply(f fn(int) -> int) -> int:
    return f(1)

c := ^5
apply(|x| x + c.*)

--cytest: error
--CompileError: Expected argument `fn(int) -> int`, found `Func[fn(int) -> int]`, when calling `fn apply(fn(int) -> int) -> int`. The lambda captures `c`, so it is a closure, which `fn(int) -> int` can not hold. Declare the parameter as `Func[fn(int) -> int]`, or `&OpaqueFunc[fn(int) -> int]` if the function only calls it.
--
--@MainPath():5:7:
--apply(|x| x + c.*)
--      ^~~~~~~~~~~
--