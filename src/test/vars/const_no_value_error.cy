fn log(a int):
    pass
const K = log(1)

--cytest: error
--CompileError: The expression has no value, so `K` cannot be declared with it. Write the expression as a statement of its own.
--
--@MainPath():3:11:
--const K = log(1)
--          ^~~~~~
--
