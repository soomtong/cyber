type U cunion:
    case w i64
    case f float

u := U.w(1)
u.w = 2.5

--cytest: error
--CompileError: Expected type `int`, found `float`.
--
--@MainPath():6:7:
--u.w = 2.5
--      ^~~
--
