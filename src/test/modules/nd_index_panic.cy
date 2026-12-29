use nd
m := nd.zeros(2, 3)
print(m[1, 3])

--cytest: panic
--panic: The column 3 is out of bounds for the shape [2, 3].
--
--[trace]
--nd:280:9 Nd.at:
--        panic('The column %{c} is out of bounds for the shape %{self.shape_text()}.')
--        ^
--nd:291:22 Nd.@index:
--    return self.data[self.at(r, c)]
--                     ^
--@MainPath():3:7 main:
--print(m[1, 3])
--      ^
