-- A number literal expression argument is checked for an ambiguous call like a literal: `p(1)` is (N-244).
fn p(a float) -> str:
    return 'float'
fn p(a ?int) -> str:
    return 'option int'

print(p(-1))

--cytest: error
--CompileError: The call is ambiguous: both `fn p(?int) -> str` and `fn p(float) -> str` match, and neither is more specific. Write `p(?int(-1))` or `p(float(-1))`.
--
--@MainPath():7:7:
--print(p(-1))
--      ^~~~~
--
