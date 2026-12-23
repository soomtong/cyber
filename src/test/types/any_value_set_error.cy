fn f(x Set[Any]):
    pass

--cytest: error
--CompileError: `Any` is not the type of a value. It can not be held by `Set[Any]`. It only constrains a template parameter, such as `[T Any]`.
--
--@MainPath():1:8:
--fn f(x Set[Any]):
--       ^~~~~~~~
--core:3619:1:
--type Set[T Any]:
--^~~~~~~~~~~~~~~~
--
