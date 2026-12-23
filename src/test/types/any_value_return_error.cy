fn f(n int) -> Any:
    return f(n)

--cytest: error
--CompileError: `Any` is not the type of a value. It can not be a return type. It only constrains a template parameter, such as `[T Any]`.
--
--@MainPath():1:16:
--fn f(n int) -> Any:
--               ^~~
--
