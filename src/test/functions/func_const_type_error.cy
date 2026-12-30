fn double(a int) -> int:
    return a * 2
const K fn(str) -> str = double

--cytest: error
--CompileError: Expected type `fn(str) -> str`, found `funcsym(int) -> int`.
--
--@MainPath():3:26:
--const K fn(str) -> str = double
--                         ^~~~~~
--
