fn f(x int) -> int:
	y := x
    return y

--cytest: error
--ParseError: Expected tabs for the indentation.
--
--@MainPath():3:5:
--    return y
--    ^
--
