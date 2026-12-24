global a int = 123
global b int = 234

--cytest: error
--ParseError: Expected a name for the global.
--
--@MainPath():12:7:
--global
--      ^
--

global