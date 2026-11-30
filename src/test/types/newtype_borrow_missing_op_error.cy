type Meters(float):
    with Borrow[`+`]

_ = Meters{1} * Meters{2}

--cytest: error
--CompileError: Can not find the symbol `*` for `Meters`.
--
--@MainPath():4:5:
--_ = Meters{1} * Meters{2}
--    ^~~~~~~~~~~~~~~~~~~~~
--
