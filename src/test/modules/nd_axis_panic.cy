use nd
_ = nd.zeros(4, 3).sum({axis: 2})

--cytest: panic
--panic: The axis of a matrix is 0 or 1, not 2.
--
--[trace]
--nd:853:9 Nd.reduce:
--        panic('The axis of a matrix is 0 or 1, not %{axis}.')
--        ^
--nd:864:12 Nd.sum:
--    return self.reduce(ReduceSum, opts.axis, 0, opts.skip_nan)
--           ^
--@MainPath():2:5 main:
--_ = nd.zeros(4, 3).sum({axis: 2})
--    ^
