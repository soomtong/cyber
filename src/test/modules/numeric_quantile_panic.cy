use numeric
_ = numeric.zeros(3).quantile(50)

--cytest: panic
--panic: A quantile is for a share from 0 to 1, not 50.0.
--
--[trace]
--numeric:1388:9 check_share:
--        panic('A quantile is for a share from 0 to 1, not %{p}.')
--        ^
--numeric:1372:15 NdArray.quantile:
--    quantile_(check_share(p), 1, false, 1, self.len(), all.data, 0, 0, 1, all.data, res)
--              ^
--@MainPath():2:5 main:
--_ = numeric.zeros(3).quantile(50)
--    ^
