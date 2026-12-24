fn main(a int):
    pass

--cytest: error
--CompileError: The `main` function takes no parameters.
--
--@MainPath():1:1:
--fn main(a int):
--^~~~~~~~~~~~~~~
--