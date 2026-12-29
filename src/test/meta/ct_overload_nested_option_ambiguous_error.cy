-- A literal that both `??str` and `?str` take at compile time is ambiguous when `??str` is declared first (N-272).
fn g(a ??str) -> int:
    return 5
fn g(a ?str) -> int:
    return 6

const D = g('x')
print(D)

--cytest: error
--CompileError: The call is ambiguous: both `fn g(??str) -> int` and `fn g(?str) -> int` match, and neither is more specific. Write `g(??str('x'))` or `g(?str('x'))`.
--
--@MainPath():7:11:
--const D = g('x')
--          ^~~~~~
--
