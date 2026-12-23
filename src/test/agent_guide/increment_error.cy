-- docs/agent-guide.md: `i++` is `i += 1`.
i := 0
i++

--cytest: error
--ParseError: Expected right operand.
--
--@MainPath():3:3:
--i++
--  ^
--
