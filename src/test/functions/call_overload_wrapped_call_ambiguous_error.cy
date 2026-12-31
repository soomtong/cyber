-- A call in parentheses or in a larger argument is checked by its type for an ambiguous call, like the call alone
-- (`k(b3())`) and like at compile time (N-310).
fn b3() -> byte:
    return 3
fn k(a int) -> int:
    return 1
fn k(a ?byte) -> int:
    return 2
print(k(b3() + 1))

--cytest: error
--CompileError: The call is ambiguous: both `fn k(int) -> int` and `fn k(?byte) -> int` match, and neither is more specific. Write `k(int(b3() + 1))` or `k(?byte(b3() + 1))`.
--
--@MainPath():9:7:
--print(k(b3() + 1))
--      ^~~~~~~~~~~
--
