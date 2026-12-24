a, b.c := 1, 2

--cytest: error
--ParseError: Expected a variable name in the declaration.
--
--@MainPath():1:4:
--a, b.c := 1, 2
--   ^
--