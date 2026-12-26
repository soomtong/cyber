type Cents(int)

const A = Cents{}

--cytest: error
--CompileError: Expected 1 arguments, found 0.
--
--@MainPath():3:16:
--const A = Cents{}
--               ^~
--
