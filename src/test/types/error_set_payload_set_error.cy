type A error:
    case X

type B error:
    case Z

fn f() -> B!A:
    return A.X

--cytest: error
--CompileError: Expected `B!A`, found `A`. An error value is always the error case of a result, and `B` does not have its names. A result cannot hold an error value as its payload: return a struct that holds it.
--
--@MainPath():8:12:
--    return A.X
--           ^~~
--
