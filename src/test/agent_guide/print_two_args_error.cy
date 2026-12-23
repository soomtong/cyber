-- docs/agent-guide.md: `print` takes one argument.
a := 1
b := 2
print(a, b)

--cytest: error
--CompileError: Expected `1` arguments, found `2`, when calling the function `fn print(Infer) -> void`.
--
--@MainPath():4:1:
--print(a, b)
--^~~~~~~~~~~
--
