type Meters(float):
    with Borrow[`+`]

_ = Meters{1} + 2

--cytest: error
--CompileError: Expected type `Meters`, got `int`.
--
--@MainPath():4:17:
--_ = Meters{1} + 2
--                ^
--
