fn f[T Any](x T) -> int:
    return 1

print(f[Any](1))

--cytest: error
--CompileError: `Any` is not the type of a value. It can not be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.
--
--@MainPath():1:15:
--fn f[T Any](x T) -> int:
--              ^
--@MainPath():4:7:
--print(f[Any](1))
--      ^~~~~~
--
