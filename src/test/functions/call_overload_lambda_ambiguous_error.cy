fn q(a ?int, b int) -> int:
    return 1
fn q(a int, b ?int) -> int:
    return 2
fn m(f fn(?int) -> %U, x str) -> U:
    return f(5)
fn m(f fn(int) -> %U, x int) -> U:
    return f(5)

-- The lambda is checked with `a ?int` for the first candidate of `m` and with `a int` for the second: the call in it
-- is checked for ambiguity under each.
print(m(|a| q(a, 2), 1))

--cytest: error
--CompileError: The call is ambiguous: both `fn q(?int, int) -> int` and `fn q(int, ?int) -> int` match, and neither is more specific. Write `q(?int(a), 2)` or `q(int(a), 2)`.
--
--@MainPath():12:13:
--print(m(|a| q(a, 2), 1))
--            ^~~~~~~
--
