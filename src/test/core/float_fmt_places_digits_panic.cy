_ = 1.5.fmt({places: 2, digits: 3})

--cytest: panic
--panic: Give `places` or `digits`, not both.
--
--[trace]
--core:1156:16 Float.fmt:
--        return f64_fmt_config(self, config)
--               ^
--@MainPath():1:5 main:
--_ = 1.5.fmt({places: 2, digits: 3})
--    ^
