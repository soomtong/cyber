use numeric
print(numeric.zeros(2, 3).div_col(numeric.zeros(3)))

--cytest: panic
--panic: A vector of 3 numbers does not fit the columns of the shape [2, 3].
--
--[trace]
--numeric:639:9 NdArray.each_col:
--        panic('A vector of %{v.dims[0]} numbers does not fit the columns of the shape %{self.shape_text()}.')
--        ^
--numeric:680:44 NdArray.div_col:
--    return self.with_array('divide', Div, &self.each_col(&v))
--                                           ^
--@MainPath():2:7 main:
--print(numeric.zeros(2, 3).div_col(numeric.zeros(3)))
--      ^
