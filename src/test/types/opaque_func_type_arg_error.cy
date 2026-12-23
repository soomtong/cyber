fn f(x &OpaqueFunc[int]):
    pass

--cytest: error
--CompileError: `OpaqueFunc` takes a function type, such as `OpaqueFunc[fn() -> int]`. Found `int`.
--
--@MainPath():1:9:
--fn f(x &OpaqueFunc[int]):
--        ^~~~~~~~~~~~~~~
--
