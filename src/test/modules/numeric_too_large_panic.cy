use numeric
_ = numeric.zeros(1 << 40, 1 << 40)

--cytest: panic
--panic: An array of the shape [1099511627776, 1099511627776] is too large.
--
--[trace]
--numeric:182:9 count:
--        panic('An array of the shape [%{rows}, %{cols}] is too large.')
--        ^
--numeric:294:25 full:
--    return wrap([]float(count(rows, cols), v), rows, cols)
--                        ^
--numeric:278:12 zeros:
--    return full(rows, cols, 0.0)
--           ^
--@MainPath():2:5 main:
--_ = numeric.zeros(1 << 40, 1 << 40)
--    ^
