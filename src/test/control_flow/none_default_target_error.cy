var q int = if (true) 1 else none

--cytest: error
--CompileError: `none` needs a `?T` type here, found `Int`.
--
--@MainPath():1:30:
--var q int = if (true) 1 else none
--                             ^~~~
--
