-- docs/agent-guide.md: no keyword arguments.
fn f(a int) -> int:
    return a
print(f(a=1))

--cytest: error
--ParseError: Expected closing parenthesis.
--
--@MainPath():4:10:
--print(f(a=1))
--         ^
--
