-- docs/agent-guide.md: logic is `and`, `or`, `not`.
a := true
b := false
print(a && b)

--cytest: error
--CompileError: Can not find the symbol `&&` for `bool`.
--
--@MainPath():4:7:
--print(a && b)
--      ^~~~~~
--
