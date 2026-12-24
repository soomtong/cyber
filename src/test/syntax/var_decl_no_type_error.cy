var total = 1 + 2
print(total)

--cytest: error
--ParseError: Expected a type for the variable. Write `total := 1 + 2` to infer the type, or `var total T = 1 + 2`.
--
--@MainPath():1:11:
--var total = 1 + 2
--          ^
--
