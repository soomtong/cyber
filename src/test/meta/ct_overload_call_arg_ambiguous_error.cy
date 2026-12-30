-- A call argument of a compile-time call is checked for an ambiguous call by its value, evaluated once (N-274).
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2
fn n() -> int:
    return 1

const E = p(n())
print(E)

--cytest: error
--CompileError: The call is ambiguous: both `fn p(float) -> int` and `fn p(?int) -> int` match, and neither is more specific. Write `p(float(n()))` or `p(?int(n()))`.
--
--@MainPath():9:11:
--const E = p(n())
--          ^~~~~~
--
