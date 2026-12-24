global
global a = 123
global b = 234

--cytest: error
--ParseError: Expected a name for the global.
--
--@MainPath():1:7:
--global
--      ^
--