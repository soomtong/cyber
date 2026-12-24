res := Result[int, error](error.Invalid)
_ = res!

--cytest: panic
--panic: Unwrapped the error `error.Invalid`.
--
--[trace]
--@MainPath():2:5 main:
--_ = res!
--    ^
--