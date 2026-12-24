fn main() -> error:
    return error.Boom

--cytest: panic
--panic: Unwrapped the error `error.Boom`.
--
--[trace]
--@MainPath():1:1 main:
--fn main() -> error:
--^
--