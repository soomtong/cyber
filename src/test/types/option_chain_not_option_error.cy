n := 5
r := n?.checked_add(1)

--cytest: error
--CompileError: Expected an option before `?.`, found `int`. The value is never `none`, so use `.`.
--
--@MainPath():2:6:
--r := n?.checked_add(1)
--     ^
--
