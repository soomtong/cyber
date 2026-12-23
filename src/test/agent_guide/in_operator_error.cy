-- docs/agent-guide.md: `x in xs` is `xs.contains(x)`.
xs := {1, 2}
print(1 in xs)

--cytest: error
--ParseError: Expected closing parenthesis.
--
--@MainPath():3:9:
--print(1 in xs)
--        ^
--
