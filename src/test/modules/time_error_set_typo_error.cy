use time

dt := time.parse('2026-11-15') !else |err|:
    if err == error.Sytax:
        panic('not a timestamp')
    panic('out of range')

--cytest: error
--CompileError: `error.Sytax` is not in the error set `time.ParseError`, so the comparison is always false. Did you mean `error.Syntax`? Its names are `Range` and `Syntax`.
--
--@MainPath():4:15:
--    if err == error.Sytax:
--              ^~~~~~~~~~~
--
