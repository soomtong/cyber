type Hidden(-str)

_ = str(Hidden{'x'})

--cytest: error
--CompileError: Can not convert `Hidden` to `str`: its field is private. Read it with `.0` in the module that declares it.
--
--core:4717:13:
--            meta.error(why + 'Read it with `.0` in the module that declares it.')
--            ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `str.@init[Hidden]` here:
--@MainPath():3:5:
--_ = str(Hidden{'x'})
--    ^~~~~~~~~~~~~~~~
--
