type Meters(float):
    with Borrow[`+`]

type Secs(float)

_ = Meters{1} + Secs{2}

--cytest: error
--CompileError: Expected type `Meters`, got `Secs`.
--
--@MainPath():6:17:
--_ = Meters{1} + Secs{2}
--                ^~~~~~~
--
