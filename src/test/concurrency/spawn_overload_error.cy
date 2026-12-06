fn show(a int) -> str:
    return 'int'

fn show(a str) -> str:
    return 'str'

_ = spawn show(1)

--cytest: error
--CompileError: `spawn show(..)` can not choose between the overloads of `show` that take 1 argument. Spawn a function that is not overloaded, which calls it.
--
--@MainPath():7:11:
--_ = spawn show(1)
--          ^~~~
--