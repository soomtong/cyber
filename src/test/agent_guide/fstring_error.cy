-- docs/agent-guide.md: an f-string is `'%{x}'`.
x := 1
print(f"{x}")

--cytest: error
--ParseError: Expected closing parenthesis.
--
--@MainPath():3:8:
--print(f"{x}")
--       ^
--
