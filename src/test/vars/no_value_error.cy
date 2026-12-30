fn log(a int):
    pass
k := log(1)

--cytest: error
--CompileError: The expression has no value, so `k` cannot be declared with it. Write the expression as a statement of its own.
--
--@MainPath():3:6:
--k := log(1)
--     ^~~~~~
--
