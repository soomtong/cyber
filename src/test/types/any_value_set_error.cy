fn f(x Set[Any]):
    pass

--cytest: error
--CompileError: `Any` is not the type of a value. It can not be the type of a parameter. It only constrains a template parameter, such as `[T Any]`. A function parameter of any type is written `x %T`.
--
--core:3429:28:
--type HashFn[T Any] = fnsym(T) -> int
--                           ^
--core:3429:1:
--type HashFn[T Any] = fnsym(T) -> int
--^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--core:3733:1:
--type HashMap[K Any, V Any, const HASH HashFn[K], const EQ EqFn[K]]:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--core:3610:10:
--    -map Map[T, bool]
--         ^~~~~~~~~~~~
--core:3608:1:
--type Set[T Any]:
--^~~~~~~~~~~~~~~~
--While specializing `HashFn[Any]` here:
--core:3733:39:
--type HashMap[K Any, V Any, const HASH HashFn[K], const EQ EqFn[K]]:
--                                      ^~~~~~~~~
--While specializing `Set[Any]` here:
--@MainPath():1:8:
--fn f(x Set[Any]):
--       ^~~~~~~~
--
