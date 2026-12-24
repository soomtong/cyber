-- docs/agent-guide.md: one statement per line.
x := 1; y := 2

--cytest: error
--ParseError: Expected the end of the line or file, found semicolon.
--
--@MainPath():2:7:
--x := 1; y := 2
--      ^
--
