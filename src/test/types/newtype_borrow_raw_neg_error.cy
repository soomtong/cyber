type Mask(byte):
    with Borrow[`-`]

_ = -Mask{1}

--cytest: error
--CompileError: `byte` has no unary `-`.
--
--@MainPath():4:5:
--_ = -Mask{1}
--    ^~~~~~~~
--
