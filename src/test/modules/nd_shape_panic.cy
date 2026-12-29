use nd
_ = nd.zeros(2, 3) + nd.zeros(3, 2)

--cytest: panic
--panic: Cannot add arrays of shapes [2, 3] and [3, 2].
--
--[trace]
--nd:406:9 Nd.apply:
--        panic('Cannot %{verb} arrays of shapes %{self.shape_text()} and %{o.shape_text()}.')
--        ^
--nd:433:5 Nd.with_array:
--    self.apply(verb, op, o, res)
--    ^
--nd:444:12 Nd.+:
--    return self.with_array('add', Add, o)
--           ^
--@MainPath():2:5 main:
--_ = nd.zeros(2, 3) + nd.zeros(3, 2)
--    ^
