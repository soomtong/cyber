fn f(a int, b int) -> str:
    return 'int'
fn f(a str, b str) -> str:
    return 'str'

-- `f(str, str)` is tried first for the string literal, but the error names the first declared of the overloads
-- that got as far through the arguments.
print(f('a', 1.5))

--cytest: error
--CompileError: Expected argument `int`, found `float`, when calling `fn f(int, int) -> str`.
--
--@MainPath():8:14:
--print(f('a', 1.5))
--             ^~~
--
