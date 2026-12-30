use numeric
m := numeric.zeros(2, 3)
print(m[1, 3])

--cytest: panic
--panic: The column 3 is out of bounds for the shape [2, 3].
--
--[trace]
--numeric:515:9 NdArray.at:
--        panic('The column %{c} is out of bounds for the shape %{self.shape_text()}.')
--        ^
--numeric:526:22 NdArray.@index:
--    return self.data[self.at(r, c)]
--                     ^
--@MainPath():3:7 main:
--print(m[1, 3])
--      ^
