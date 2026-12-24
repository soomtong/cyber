-- docs/agent-guide.md: a slice bound of a string that is negative or too large panics.
s := 'ab'
print(s[0..5])

--cytest: panic
--panic: Out of bounds.
--
--[trace]
--@MainPath():3:7 main:
--print(s[0..5])
--      ^
