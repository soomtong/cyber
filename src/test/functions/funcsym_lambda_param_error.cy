f := fn(g fnsym(int) -> int) => 1

--cytest: error
--CompileError: The type `funcsym(int) -> int` is a compile-time function symbol and can not be passed at run time. Take it as a `const` template parameter, `type W[const F fnsym(int) -> int]`, or use a function type `fn(int) -> int`.
--
--@MainPath():1:11:
--f := fn(g fnsym(int) -> int) => 1
--          ^~~~~~~~~~~~~~~~~
--
