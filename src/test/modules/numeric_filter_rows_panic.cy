use numeric
m := numeric.zeros(3, 2)
_ = m.filter_rows(m[0, ..] > 1)

--cytest: panic
--panic: The mask has 2 elements, the matrix 3 rows.
--
--[trace]
--numeric:1233:9 NdArray.filter_rows:
--        panic('The mask has %{mask.dims[0]} elements, the matrix %{self.dims[0]} rows.')
--        ^
--@MainPath():3:5 main:
--_ = m.filter_rows(m[0, ..] > 1)
--    ^
