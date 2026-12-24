-- docs/agent-guide.md: Python's conditional expression is `if (c) a else b`.
c := true
x := 1 if c else 2

--cytest: error
--ParseError: Expected the end of the line or file, found if_k.
--
--@MainPath():3:8:
--x := 1 if c else 2
--       ^
--
