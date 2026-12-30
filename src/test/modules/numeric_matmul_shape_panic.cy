use numeric
print(numeric.zeros(2, 3).matmul(numeric.zeros(2, 3)))

--cytest: panic
--panic: `matmul` needs as many columns as the other matrix has rows, not 3 and 2.
--
--[trace]
--numeric:1407:9 NdArray.matmul:
--        panic('`matmul` needs as many columns as the other matrix has rows, not %{inner} and %{o.dims[0]}.')
--        ^
--@MainPath():2:7 main:
--print(numeric.zeros(2, 3).matmul(numeric.zeros(2, 3)))
--      ^
