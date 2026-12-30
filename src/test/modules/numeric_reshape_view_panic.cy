use numeric
_ = numeric.zeros(4, 3)[.., 1].reshape(2, 2)

--cytest: panic
--panic: Cannot reshape a view whose elements are not side by side. Call `copy()` first.
--
--[trace]
--numeric:563:9 NdArray.check_reshape:
--        panic('Cannot reshape a view whose elements are not side by side. Call `copy()` first.')
--        ^
--numeric:573:5 NdArray.reshape:
--    self.check_reshape(count(rows, cols), '[%{rows}, %{cols}]')
--    ^
--@MainPath():2:5 main:
--_ = numeric.zeros(4, 3)[.., 1].reshape(2, 2)
--    ^
