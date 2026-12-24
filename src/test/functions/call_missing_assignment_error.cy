foo()

fn foo() -> int:
    return 123

--cytest: error
--CompileError: A value of the type `int` is not used. Write `_ = foo()` to drop it.
--
--@MainPath():1:1:
--foo()
--^~~~~
--