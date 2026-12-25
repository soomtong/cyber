_ = 1.5.fmt({digits: 0})

--cytest: panic
--panic: Invalid digits 0. Expected 1 to 17.
--
--[trace]
--core:1142:16 Float.fmt:
--        return f64_fmt_config(self, config)
--               ^
--@MainPath():1:5 main:
--_ = 1.5.fmt({digits: 0})
--    ^
