var r Result[int, str] = 1

--cytest: error
--CompileError: The error type of a result (`Result[T, E]`) must be `error` or an error set, found `str`.
--
--@MainPath():1:7:
--var r Result[int, str] = 1
--      ^~~~~~~~~~~~~~~~
--
