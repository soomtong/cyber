-- docs/agent-guide.md: a negative index panics. Use `xs.last()`.
xs := {1, 2}
print(xs[-1])

--cytest: panic
--panic: The index -1 is out of bounds.
--
--[trace]
--@MainPath():3:7 main:
--print(xs[-1])
--      ^
