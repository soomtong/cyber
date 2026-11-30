type A error:
    case X

type Box[T Any]:
    v T

fn un(b Box[A!%T]) -> T:
    return b.v !else panic('failed')

--cytest: error
--CompileError: `!` unwraps a result and can not be evaluated here. `E!%T` infers `T` only as a parameter type or after `?` (`res A!%T`, `res ?A!%T`), not inside a type argument such as `Box[A!%T]`. Infer `T` from another parameter, or take `Box[%B]`.
--
--@MainPath():7:13:
--fn un(b Box[A!%T]) -> T:
--            ^~
--
