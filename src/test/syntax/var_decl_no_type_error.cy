var total = 1 + 2
print(total)

--cytest: error
--ParseError: Expected variable type. Write `total := 1 + 2` to infer the type, or `var total T = 1 + 2`.
--
--@MainPath():1:11:
--var total = 1 + 2
--          ^
--
