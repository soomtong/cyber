-- A literal in parentheses is checked for an ambiguous call like the literal, beside a call argument (N-244).
fn w(a int, b float) -> str:
    return 'float'
fn w(a int, b ?int) -> str:
    return 'option int'
fn get() -> int:
    return 1

print(w(get(), (1)))

--cytest: error
--CompileError: The call is ambiguous: both `fn w(int, ?int) -> str` and `fn w(int, float) -> str` match, and neither is more specific. Write `w(get(), ?int((1)))` or `w(get(), float((1)))`.
--
--@MainPath():9:7:
--print(w(get(), (1)))
--      ^~~~~~~~~~~~~
--
