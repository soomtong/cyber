fn one() -> int:
    return 1

f := fiber one()

--cytest: error
--CompileError: The entry function of a fiber must return `void`.
--
--@MainPath():4:6:
--f := fiber one()
--     ^~~~~~~~~~~
--
