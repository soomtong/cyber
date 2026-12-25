global m Map[str, int] = Map[str, int]{a: 1}
global n Map[str, int] = m

--cytest: error
--CompileError: Cannot copy `Map[str, int]`: a member of the type implements `NoCopy`.
--
--@MainPath():2:26:
--global n Map[str, int] = m
--                         ^
--
