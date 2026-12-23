fn f(x Any) -> int:
    return 1

print(f(3))

--cytest: error
--CompileError: `Any` is not the type of a value. It can not be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.
--
--@MainPath():1:8:
--fn f(x Any) -> int:
--       ^~~
--
