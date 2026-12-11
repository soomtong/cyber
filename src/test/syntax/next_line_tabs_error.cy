fn f(x int) -> int:
    y := x
	return y

--cytest: error
--ParseError: Expected spaces for indentation.
--
--@MainPath():3:2:
--	return y
-- ^
--
