type Meters(float):
    with Ops[`+`]

_ = Meters{1} + 2

--cytest: error
--CompileError: Expected type `Meters`, found `int`.
--
--@MainPath():4:17:
--_ = Meters{1} + 2
--                ^
--
