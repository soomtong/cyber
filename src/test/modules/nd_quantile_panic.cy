use nd
_ = nd.zeros(3).quantile(50)

--cytest: panic
--panic: A quantile is for a share from 0 to 1, not 50.0.
--
--[trace]
--nd:976:9 check_share:
--        panic('A quantile is for a share from 0 to 1, not %{p}.')
--        ^
--nd:960:15 Nd.quantile:
--    quantile_(check_share(p), 1, false, 1, self.len(), all.data, 0, 0, 1, all.data, res)
--              ^
--@MainPath():2:5 main:
--_ = nd.zeros(3).quantile(50)
--    ^
