type Cents(int)

const A = Cents{1, 2}

--cytest: error
--CompileError: Expected 1 arguments, found 2.
--
--@MainPath():3:16:
--const A = Cents{1, 2}
--               ^~~~~~
--
