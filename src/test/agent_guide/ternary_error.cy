-- docs/agent-guide.md: Python's conditional expression is `if (c) a else b`.
c := true
x := 1 if c else 2

--cytest: error
--ParseError: Expected end of line or file. Got if_k.
--
--@MainPath():3:8:
--x := 1 if c else 2
--       ^
--
