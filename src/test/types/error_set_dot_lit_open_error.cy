fn find(n int) -> !int:
    if n < 0:
        return .NotFound
    return n

--cytest: error
--CompileError: Cannot infer `.NotFound` from an open `error`, which can hold any name. Write `error.NotFound`, or declare an error set.
--
--@MainPath():3:16:
--        return .NotFound
--               ^~~~~~~~~
--
