use nd
_ = nd.zeros(1 << 40, 1 << 40)

--cytest: panic
--panic: An array of the shape [1099511627776, 1099511627776] is too large.
--
--[trace]
--nd:171:9 count:
--        panic('An array of the shape [%{rows}, %{cols}] is too large.')
--        ^
--nd:279:25 full:
--    return wrap([]float(count(rows, cols), v), rows, cols)
--                        ^
--nd:263:12 zeros:
--    return full(rows, cols, 0.0)
--           ^
--@MainPath():2:5 main:
--_ = nd.zeros(1 << 40, 1 << 40)
--    ^
