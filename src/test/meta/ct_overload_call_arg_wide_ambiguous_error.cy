-- A call inside a larger argument is evaluated once like a call argument, and its value is checked for an ambiguous
-- call the same way (N-275).
fn n() -> int:
    return 3
fn p(a float) -> int:
    return 1
fn p(a ?int) -> int:
    return 2
const E = p(n() + 1)

--cytest: error
--CompileError: The call is ambiguous: both `fn p(float) -> int` and `fn p(?int) -> int` match, and neither is more specific. Write `p(float(n() + 1))` or `p(?int(n() + 1))`.
--
--@MainPath():9:11:
--const E = p(n() + 1)
--          ^~~~~~~~~~
--
