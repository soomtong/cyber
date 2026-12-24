fn f(x Generator[int]):
    pass

--cytest: error
--CompileError: `Generator` takes a function type, such as `Generator[fn() -> int]`, but found `int`.
--
--@MainPath():1:8:
--fn f(x Generator[int]):
--       ^~~~~~~~~~~~~~
--core:6824:1:
--type Generator[FnPtr Any]:
--^~~~~~~~~~~~~~~~~~~~~~~~~~
--
