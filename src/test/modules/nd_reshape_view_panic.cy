use nd
_ = nd.zeros(4, 3)[.., 1].reshape(2, 2)

--cytest: panic
--panic: Cannot reshape a view whose elements are not side by side. Call `copy()` first.
--
--[trace]
--nd:563:9 Nd.check_reshape:
--        panic('Cannot reshape a view whose elements are not side by side. Call `copy()` first.')
--        ^
--nd:573:5 Nd.reshape:
--    self.check_reshape(count(rows, cols), '[%{rows}, %{cols}]')
--    ^
--@MainPath():2:5 main:
--_ = nd.zeros(4, 3)[.., 1].reshape(2, 2)
--    ^
