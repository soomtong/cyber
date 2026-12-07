scope |s|:
    s.timeout(20)

--cytest: error
--CompileError: Expected argument `Duration`, found `int`, when calling `fn timeout(&&Scope, Duration) -> void`.
--
--@MainPath():2:15:
--    s.timeout(20)
--              ^~
--
