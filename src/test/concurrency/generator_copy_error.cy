generator fn gen() -> int:
    yield 1
x := gen().*

--cytest: error
--CompileError: Cannot copy `Generator[fn() -> int]`: the type implements `NoCopy`.
--
--@MainPath():3:6:
--x := gen().*
--     ^~~~~~~
--
