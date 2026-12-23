-- docs/agent-guide.md: `len(xs)` is `xs.len()`.
xs := {1, 2}
print(len(xs))

--cytest: error
--CompileError: Undeclared variable `len`.
--
--@MainPath():3:7:
--print(len(xs))
--      ^~~
--
