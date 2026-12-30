use numeric
_ = numeric.zeros(0).min()

--cytest: panic
--panic: An empty array has no least or greatest number.
--
--[trace]
--numeric:931:9 NdArray.extreme:
--        panic('An empty array has no least or greatest number.')
--        ^
--numeric:911:12 NdArray.min:
--    return self.extreme(false)
--           ^
--@MainPath():2:5 main:
--_ = numeric.zeros(0).min()
--    ^
