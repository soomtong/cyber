use nd
_ = nd.zeros(1 << 40, 1 << 40)

--cytest: panic
--panic: An array of the shape [1099511627776, 1099511627776] is too large.
--
--[trace]
--nd:140:9 count:
--        panic('An array of the shape [%{rows}, %{cols}] is too large.')
--        ^
--nd:189:25 full:
--    return wrap([]float(count(rows, cols), v), rows, cols)
--                        ^
--nd:173:12 zeros:
--    return full(rows, cols, 0.0)
--           ^
--@MainPath():2:5 main:
--_ = nd.zeros(1 << 40, 1 << 40)
--    ^
