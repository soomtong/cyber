type E1 enum:
    case a
    case b

type E2 enum:
    case a
    case b
    case c

fn f(e E1) -> int:
    switch e:
        case E2.c:
            return 1
        else:
            return 0

--cytest: error
--CompileError: Expected type `E1`, found `E2`.
--
--@MainPath():12:14:
--        case E2.c:
--             ^~~~
--
