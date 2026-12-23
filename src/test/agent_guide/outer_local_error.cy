-- docs/agent-guide.md: a function can not read an outer local.
x := 1
fn f() -> int:
    return x
print(f())

--cytest: error
--CompileError: Undeclared variable `x`.
--
--@MainPath():4:12:
--    return x
--           ^
--
