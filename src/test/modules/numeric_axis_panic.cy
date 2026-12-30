use numeric
_ = numeric.zeros(4, 3).sum({axis: 2})

--cytest: panic
--panic: The axis of a matrix is 0 or 1, not 2.
--
--[trace]
--numeric:853:9 NdArray.reduce:
--        panic('The axis of a matrix is 0 or 1, not %{axis}.')
--        ^
--numeric:864:12 NdArray.sum:
--    return self.reduce(ReduceSum, opts.axis, 0, opts.skip_nan)
--           ^
--@MainPath():2:5 main:
--_ = numeric.zeros(4, 3).sum({axis: 2})
--    ^
