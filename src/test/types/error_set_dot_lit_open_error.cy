fn find(n int) -> !int:
    if n < 0:
        return .NotFound
    return n

--cytest: error
--CompileError: Can not infer `.NotFound` from an open `error`: it can hold any name. Write `error.NotFound`, or declare an error set.
--
--@MainPath():3:16:
--        return .NotFound
--               ^~~~~~~~~
--
