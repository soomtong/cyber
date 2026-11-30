type P(a int, b int):
    with Borrow[`+`]

_ = P{1, 2}

--cytest: error
--CompileError: `with Borrow` is for a newtype, a tuple with one field: `type Meters(float)`. `P` has 2 fields.
--
--@MainPath():2:10:
--    with Borrow[`+`]
--         ^~~~~~~~~~~
--@MainPath():1:1:
--type P(a int, b int):
--^~~~~~~~~~~~~~~~~~~
--
