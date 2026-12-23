-- docs/agent-guide.md: a bitwise operator takes ints.
i := 1
f := 2.0
print(i << f)

--cytest: error
--CompileError: Expected `int`, found `float`.
--
--@MainPath():4:12:
--print(i << f)
--           ^
--
