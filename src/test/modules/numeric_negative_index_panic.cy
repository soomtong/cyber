use numeric
v := numeric.zeros(2)
print(v[-1])

--cytest: panic
--panic: The index -1 is out of bounds for 2 elements.
--
--[trace]
--numeric:377:9 NdArray.at:
--        panic('The index %{i} is out of bounds for %{self.dims[0]} elements.')
--        ^
--numeric:391:22 NdArray.@index:
--    return self.data[self.at(i)]
--                     ^
--@MainPath():3:7 main:
--print(v[-1])
--      ^
