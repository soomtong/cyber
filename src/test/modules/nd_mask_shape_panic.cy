use nd
v := nd.zeros(3)
_ = v[nd.zeros(2) > 1]

--cytest: panic
--panic: Cannot select from arrays of shapes [3] and [2].
--
--[trace]
--nd:594:9 Nd.check_shape:
--        panic('Cannot %{verb} arrays of shapes %{self.shape_text()} and %{o.shape_text()}.')
--        ^
--nd:1205:5 Nd.select:
--    self.check_shape('select from', &mask)
--    ^
--nd:1214:12 Nd.@index:
--    return self.select(mask)
--           ^
--@MainPath():3:5 main:
--_ = v[nd.zeros(2) > 1]
--    ^
