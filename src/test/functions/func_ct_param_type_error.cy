-- A compile-time parameter of a function whose type the instance cache can not hash is a compile error at the
-- declaration, not a compiler panic at the call (N-189). `%F float` and `%N ?int` are the same. The overload that
-- fits the call does not hide the error, whichever is declared first.
fn h(%S str, x int) -> int:
    return x

fn h(%N int, x int) -> int:
    return N + x

print(h(3, 1))

--cytest: error
--CompileError: Unsupported compile-time parameter type `str`. A compile-time parameter can be a type, an integer, a `bool`, an enum, or an `EvalStr`.
--
--@MainPath():4:9:
--fn h(%S str, x int) -> int:
--        ^~~
--