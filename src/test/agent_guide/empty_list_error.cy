-- docs/agent-guide.md: an empty list needs its type.
xs := {}

--cytest: error
--CompileError: Expected a target type or at least one element.
--
--@MainPath():2:7:
--xs := {}
--      ^~
--
