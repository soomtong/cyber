use nd
print(nd.zeros(2, 3).div_col(nd.zeros(3)))

--cytest: panic
--panic: A vector of 3 numbers does not fit the columns of the shape [2, 3].
--
--[trace]
--nd:639:9 Nd.each_col:
--        panic('A vector of %{v.dims[0]} numbers does not fit the columns of the shape %{self.shape_text()}.')
--        ^
--nd:680:44 Nd.div_col:
--    return self.with_array('divide', Div, &self.each_col(&v))
--                                           ^
--@MainPath():2:7 main:
--print(nd.zeros(2, 3).div_col(nd.zeros(3)))
--      ^
