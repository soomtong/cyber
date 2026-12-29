-- A compile-time call in a body is checked for an ambiguous call, also among the candidates that match exactly (N-272).
fn tag(x ?str) -> int:
    return 1
fn tag(x ?int) -> int:
    return 2

fn main():
    const T = tag(none)
    print(T)

--cytest: error
--CompileError: The call is ambiguous: both `fn tag(?str) -> int` and `fn tag(?int) -> int` match, and neither is more specific. Write `tag(?str(none))` or `tag(?int(none))`.
--
--@MainPath():8:15:
--    const T = tag(none)
--              ^~~~~~~~~
--
