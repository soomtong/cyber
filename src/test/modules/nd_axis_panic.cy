use nd
_ = nd.zeros(4, 3).sum({axis: 2})

--cytest: panic
--panic: The axis of a matrix is 0 or 1, not 2.
--
--[trace]
--nd:612:9 check_axis:
--        panic('The axis of a matrix is 0 or 1, not %{opts.axis}.')
--        ^
--nd:606:22 Nd.sum:
--    res := zeros(if (check_axis(opts) == 0) self.dims[1] else self.dims[0])
--                     ^
--@MainPath():2:5 main:
--_ = nd.zeros(4, 3).sum({axis: 2})
--    ^
