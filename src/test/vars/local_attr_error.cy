#[bind] var a

--cytest: error
--ParseError: Expected a declaration.
--
--@MainPath():1:9:
--#[bind] var a
--        ^
--