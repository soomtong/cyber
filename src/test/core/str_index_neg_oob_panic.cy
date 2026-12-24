s := 'abc'
_ = s[-1]

--cytest: panic
--panic: Out of bounds.
--
--[trace]
--@MainPath():2:5 main:
--_ = s[-1]
--    ^
--