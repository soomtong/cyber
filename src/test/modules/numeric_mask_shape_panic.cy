use numeric
v := numeric.zeros(3)
_ = v[numeric.zeros(2) > 1]

--cytest: panic
--panic: Cannot select from arrays of shapes [3] and [2].
--
--[trace]
--numeric:594:9 NdArray.check_shape:
--        panic('Cannot %{verb} arrays of shapes %{self.shape_text()} and %{o.shape_text()}.')
--        ^
--numeric:1205:5 NdArray.select:
--    self.check_shape('select from', &mask)
--    ^
--numeric:1214:12 NdArray.@index:
--    return self.select(mask)
--           ^
--@MainPath():3:5 main:
--_ = v[numeric.zeros(2) > 1]
--    ^
