n := int.parse('x') !else |err|:
    if err == error.InvalidChar:
        return
    return

--cytest: error
--CompileError: `error.InvalidChar` is not in the error set `ParseIntError`, so the comparison is always false. Its names are `InvalidCharacter` and `Overflow`.
--
--@MainPath():2:15:
--    if err == error.InvalidChar:
--              ^~~~~~~~~~~~~~~~~
--
