use nd
_ = nd.matrix({{1, 2}, {3}})

--cytest: panic
--panic: Row 1 has 1 numbers, row 0 has 2.
--
--[trace]
--nd:163:13 matrix:
--            panic('Row %{r} has %{xs.len()} numbers, row 0 has %{cols}.')
--            ^
--@MainPath():2:5 main:
--_ = nd.matrix({{1, 2}, {3}})
--    ^
