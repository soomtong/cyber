type Meters(float):
    with Ops[`+`]

type Secs(float)

_ = Meters{1} + Secs{2}

--cytest: error
--CompileError: Expected type `Meters`, got `Secs`.
--
--@MainPath():6:17:
--_ = Meters{1} + Secs{2}
--                ^~~~~~~
--
