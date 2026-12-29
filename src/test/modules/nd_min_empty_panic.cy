use nd
_ = nd.zeros(0).min()

--cytest: panic
--panic: An empty array has no least or greatest number.
--
--[trace]
--nd:931:9 Nd.extreme:
--        panic('An empty array has no least or greatest number.')
--        ^
--nd:911:12 Nd.min:
--    return self.extreme(false)
--           ^
--@MainPath():2:5 main:
--_ = nd.zeros(0).min()
--    ^
