scope |s|:
    s.timeout(20)

--cytest: error
--CompileError: Expected a `time.Duration`, found `int`.
--
--core:6546:9:
--        meta.error('Expected a `time.Duration`, found `' + type.name(D) + '`.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Scope.set_deadline[int]` here:
--core:6537:5:
--    self.set_deadline(d, 1)
--    ^~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Scope.timeout[int]` here:
--@MainPath():2:5:
--    s.timeout(20)
--    ^~~~~~~~~~~~~
--
