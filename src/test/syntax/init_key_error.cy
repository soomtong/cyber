m := Map[str, int]{"a": 1}

--cytest: error
--ParseError: Expected a key. A key is a name, a single-quoted string (`'a'`), a number or an expression in parentheses (`(k)`).
--
--@MainPath():1:25:
--m := Map[str, int]{"a": 1}
--                        ^
--
