fn foo() -> int:
    return 1.2

--cytest: error
--CompileError: Expected type `int`, found `float`.
--
--@MainPath():2:12:
--    return 1.2
--           ^~~
--