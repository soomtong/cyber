type Meters(float):
    with Ops[`+`]

_ = Meters{1} * Meters{2}

--cytest: error
--CompileError: Cannot find the symbol `*` for `Meters`.
--
--@MainPath():4:5:
--_ = Meters{1} * Meters{2}
--    ^~~~~~~~~~~~~~~~~~~~~
--
