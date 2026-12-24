fn size(s str) -> int:
    n := int.parse(s)!
    return n

--cytest: error
--CompileError: Expected a `!T` or `error` return type for `!`. The function `size` returns `int`, so `!` cannot pass the error on. Declare it `-> !int`, or handle the error here with `!else` or `try`.
--
--@MainPath():2:10:
--    n := int.parse(s)!
--         ^~~~~~~~~~~~~
--
