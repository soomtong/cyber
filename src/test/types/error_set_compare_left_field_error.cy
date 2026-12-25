type A error:
    case X
    case Y

type B error:
    case Z

type S:
    a A

s := S{a: error.X}
print(error.Bad == s.a)

--cytest: error
--CompileError: `error.Bad` is not in the error set `A`, so the comparison is always false. Its names are `X` and `Y`.
--
--@MainPath():12:7:
--print(error.Bad == s.a)
--      ^~~~~~~~~
--
