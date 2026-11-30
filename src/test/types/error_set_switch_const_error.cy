type A error:
    case X
    case Y

type B error:
    case Z

const K = error.Q

fn f(a A) -> int:
    switch a:
        case K:
            return 1
        else:
            return 0

--cytest: error
--CompileError: `error.Q` is not in the error set `A`. Its names are `X` and `Y`.
--
--@MainPath():12:14:
--        case K:
--             ^
--
