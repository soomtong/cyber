type A error:
    case X
    case Y

type B error:
    case Z

fn f(a A) -> int:
    switch a:
        case symbol.X:
            return 1
        case error.Y:
            return 2

--cytest: error
--CompileError: Expected type `A`, found `symbol`.
--
--@MainPath():10:14:
--        case symbol.X:
--             ^~~~~~~~
--
