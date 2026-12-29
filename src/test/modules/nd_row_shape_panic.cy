use nd
print(nd.zeros(2, 3).sub_row(nd.zeros(2)))

--cytest: panic
--panic: A vector of 2 numbers does not fit the rows of the shape [2, 3].
--
--[trace]
--nd:633:9 Nd.each_row:
--        panic('A vector of %{v.dims[0]} numbers does not fit the rows of the shape %{self.shape_text()}.')
--        ^
--nd:655:46 Nd.sub_row:
--    return self.with_array('subtract', Sub, &self.each_row(&v))
--                                             ^
--@MainPath():2:7 main:
--print(nd.zeros(2, 3).sub_row(nd.zeros(2)))
--      ^
