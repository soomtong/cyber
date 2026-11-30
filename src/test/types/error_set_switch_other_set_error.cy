type A error:
    case X
    case Y

type B error:
    case Z

fn f(a A) -> int:
    switch a:
        case B.Z:
            return 1
        else:
            return 0

--cytest: error
--CompileError: `error.Z` is not in the error set `A`. Its names are `X` and `Y`.
--
--@MainPath():10:14:
--        case B.Z:
--             ^~~
--
