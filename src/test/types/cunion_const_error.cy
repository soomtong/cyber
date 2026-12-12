type Un cunion:
    case i int
    case f float

const U = Un.i(7)

--cytest: error
--CompileError: A `cunion` value can not be made at compile time.
--
--@MainPath():5:11:
--const U = Un.i(7)
--          ^~~~~~~
--
