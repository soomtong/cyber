var q int = if (true) 1 else none

--cytest: error
--CompileError: Expected `?T` to infer `none` value, found `Int`.
--
--@MainPath():1:30:
--var q int = if (true) 1 else none
--                             ^~~~
--
