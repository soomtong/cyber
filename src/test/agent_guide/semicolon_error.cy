-- docs/agent-guide.md: one statement per line.
x := 1; y := 2

--cytest: error
--ParseError: Expected end of line or file. Got semicolon.
--
--@MainPath():2:7:
--x := 1; y := 2
--      ^
--
