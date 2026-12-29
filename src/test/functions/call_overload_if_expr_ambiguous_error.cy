-- An `if` expression argument of literals is checked for an ambiguous call like a literal: `p(1)` is (N-244). Its
-- condition can call a function.
fn p(a float) -> str:
    return 'float'
fn p(a ?int) -> str:
    return 'option int'

fn ok(n int) -> bool:
    return n > 0

n := 3
print(p(if (ok(n) and n < 5) 1 else 2))

--cytest: error
--CompileError: The call is ambiguous: both `fn p(?int) -> str` and `fn p(float) -> str` match, and neither is more specific. Write `p(?int(if (ok(n) and n < 5) 1 else 2))` or `p(float(if (ok(n) and n < 5) 1 else 2))`.
--
--@MainPath():12:7:
--print(p(if (ok(n) and n < 5) 1 else 2))
--      ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
