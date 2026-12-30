use numeric
m := numeric.zeros(2, 3)
_ = m[0, 2..5]

--cytest: panic
--panic: The index 5 is out of bounds.
--
--[trace]
--core:217:5 panic_oob:
--    panic('The index %{x} is out of bounds.')
--    ^
--core:7145:9 Range.within:
--        panic_oob(end)
--        ^
--numeric:553:10 NdArray.@index:
--    w := cs.within(self.dims[1])
--         ^
--@MainPath():3:5 main:
--_ = m[0, 2..5]
--    ^
