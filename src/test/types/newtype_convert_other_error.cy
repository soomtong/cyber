type UserId(int)

_ = float(UserId{5})

--cytest: error
--CompileError: Can not convert `UserId` to `float`: the newtype wraps another type. Convert its field, `x.0`.
--
--core:1034:9:
--        meta.error(why + 'Convert its field, `x.0`.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `float.@init[UserId]` here:
--@MainPath():3:5:
--_ = float(UserId{5})
--    ^~~~~~~~~~~~~~~~
--
