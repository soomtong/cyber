use numeric
print(numeric.zeros(2).dot(numeric.zeros(3)))

--cytest: panic
--panic: `dot` needs vectors of the same length, not 2 and 3.
--
--[trace]
--numeric:1395:9 NdArray.dot:
--        panic('`dot` needs vectors of the same length, not %{self.dims[0]} and %{o.dims[0]}.')
--        ^
--@MainPath():2:7 main:
--print(numeric.zeros(2).dot(numeric.zeros(3)))
--      ^
