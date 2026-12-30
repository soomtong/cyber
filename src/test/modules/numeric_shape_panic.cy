use numeric
_ = numeric.zeros(2, 3) + numeric.zeros(3, 2)

--cytest: panic
--panic: Cannot add arrays of shapes [2, 3] and [3, 2].
--
--[trace]
--numeric:594:9 NdArray.check_shape:
--        panic('Cannot %{verb} arrays of shapes %{self.shape_text()} and %{o.shape_text()}.')
--        ^
--numeric:599:5 NdArray.apply:
--    self.check_shape(verb, o)
--    ^
--numeric:626:5 NdArray.with_array:
--    self.apply(verb, op, o, res)
--    ^
--numeric:690:12 NdArray.+:
--    return self.with_array('add', Add, o)
--           ^
--@MainPath():2:5 main:
--_ = numeric.zeros(2, 3) + numeric.zeros(3, 2)
--    ^
