type Box[T Any]:
    v T

fn g() -> !type:
    return int

fn un(b Box[g()!]) -> int:
    return 1

--cytest: error
--CompileError: `!` unwraps a result and can not be evaluated here. A result type is written `E!T`, `!T` or `E!%T` in a parameter type.
--
--@MainPath():7:13:
--fn un(b Box[g()!]) -> int:
--            ^~~~
--