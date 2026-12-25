type A error:
    case X

type B error:
    case Y

type Box[T Any]:
    v T

fn un(b Box[A!%T]) -> T:
    return b.v !else panic('failed')

print(un(Box[B!int]{v: 3}))

--cytest: error
--CompileError: Expected type `Box[A!int]`, found `Box[B!int]`.
--
--@MainPath():13:10:
--print(un(Box[B!int]{v: 3}))
--         ^~~~~~~~~~~~~~~~
--