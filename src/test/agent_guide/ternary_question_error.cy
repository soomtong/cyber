-- docs/agent-guide.md: the ternary `c ? a : b` is `if (c) a else b`.
c := true
x := c ? 1 : 2

--cytest: error
--ParseError: Expected `else`.
--
--@MainPath():3:10:
--x := c ? 1 : 2
--         ^
--
