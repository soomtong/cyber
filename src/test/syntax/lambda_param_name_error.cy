f := fn(^a) => 1

--cytest: error
--ParseError: Expected a parameter name.
--
--@MainPath():1:9:
--f := fn(^a) => 1
--        ^
--
