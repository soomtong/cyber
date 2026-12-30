use numeric
_ = numeric.matrix({{1, 2}, {3}})

--cytest: panic
--panic: Row 1 has 1 numbers, row 0 has 2.
--
--[trace]
--numeric:303:13 matrix[float]:
--            panic('Row %{r} has %{xs.len()} numbers, row 0 has %{cols}.')
--            ^
--numeric:294:12 matrix:
--    return matrix(float, rows)
--           ^
--@MainPath():2:5 main:
--_ = numeric.matrix({{1, 2}, {3}})
--    ^
