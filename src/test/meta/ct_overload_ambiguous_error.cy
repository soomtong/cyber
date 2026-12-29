-- A compile-time call is checked for an ambiguous call like a call at run time (N-272).
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2

const E = p(1)
print(E)

--cytest: error
--CompileError: The call is ambiguous: both `fn p(?int) -> int` and `fn p(float) -> int` match, and neither is more specific. Write `p(?int(1))` or `p(float(1))`.
--
--@MainPath():7:11:
--const E = p(1)
--          ^~~~
--
