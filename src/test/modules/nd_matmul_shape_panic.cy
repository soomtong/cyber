use nd
print(nd.zeros(2, 3).matmul(nd.zeros(2, 3)))

--cytest: panic
--panic: `matmul` needs as many columns as the other matrix has rows, not 3 and 2.
--
--[trace]
--nd:1010:9 Nd.matmul:
--        panic('`matmul` needs as many columns as the other matrix has rows, not %{inner} and %{o.dims[0]}.')
--        ^
--@MainPath():2:7 main:
--print(nd.zeros(2, 3).matmul(nd.zeros(2, 3)))
--      ^
