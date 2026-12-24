type A error:
    case X
    case Y

type B error:
    case Z

fn f(a A) -> int:
    switch a:
        case 1:
            return 1
        else:
            return 0

--cytest: error
--CompileError: Expected type `A`, found `int`.
--
--@MainPath():10:14:
--        case 1:
--             ^
--
