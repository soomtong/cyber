-- A call argument has a type of its own: two overloads that it converts to are ambiguous in either declaration
-- order, as with a literal (O-23).
fn get() -> int:
    return 3

fn h(x ?int) -> str:
    return 'option'
fn h(x !int) -> str:
    return 'result'

print(h(get()))

--cytest: error
--CompileError: The call is ambiguous: both `fn h(?int) -> str` and `fn h(!int) -> str` match, and neither is more specific. Write `h(?int(get()))` or `h(as[!int] get())`.
--
--@MainPath():11:7:
--print(h(get()))
--      ^~~~~~~~
--
