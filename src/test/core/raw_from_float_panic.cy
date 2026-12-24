f := -1.0
_ = r64(f)

--cytest: panic
--panic: The conversion to `r64` would lose data.
--
--[trace]
--@MainPath():2:5 main:
--_ = r64(f)
--    ^
--