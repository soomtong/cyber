-- docs/agent-guide.md: `m[k]` on a missing key panics. Use `m.get(k)`.
m := Map[str, int]{a: 1}
print(m['b'])

--cytest: panic
--panic: The map does not have this key.
--
--[trace]
--@MainPath():3:7 main:
--print(m['b'])
--      ^
