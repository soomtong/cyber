-- docs/agent-guide.md: a list comprehension is a loop that appends.
ys := {1, 2}
xs := [y * 2 for y in ys]

--cytest: error
--ParseError: Expected `]`.
--
--@MainPath():3:14:
--xs := [y * 2 for y in ys]
--             ^
--
