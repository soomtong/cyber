p := P{x=1}

--cytest: error
--ParseError: Expected `:` between a key and a value. An initializer uses `key: value`, not `key=value`.
--
--@MainPath():1:9:
--p := P{x=1}
--        ^
--
