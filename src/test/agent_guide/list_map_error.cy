-- docs/agent-guide.md: no `map` or `filter` on a list.
xs := {1, 2}
ys := xs.map(|x| x * 2)

--cytest: error
--CompileError: Cannot find the symbol `map` in `[]int`. Did you mean `max`?
--
--@MainPath():3:10:
--ys := xs.map(|x| x * 2)
--         ^~~
--
