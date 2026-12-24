use test

type S:
    a float

o := S{}

--cytest: error
--CompileError: The field `a` has no default value and must be initialized.
--
--@MainPath():6:7:
--o := S{}
--      ^~
--