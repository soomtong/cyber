fn (&[]int) total() -> int:
    return 0

--cytest: error
--CompileError: `total` can not be declared for `[]int`. A method or a member is declared for the name of a type, in the module that declares the type. Declare a function that takes the value instead.
--
--@MainPath():1:6:
--fn (&[]int) total() -> int:
--     ^~~~~
--
