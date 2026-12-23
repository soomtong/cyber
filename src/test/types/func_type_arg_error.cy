fn f(x Func[int]):
    pass

--cytest: error
--CompileError: `Func` takes a function type, such as `Func[fn() -> int]`. Found `int`.
--
--@MainPath():1:8:
--fn f(x Func[int]):
--       ^~~~~~~~~
--
