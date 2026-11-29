n := 5
r := n?.checked_add(1)

--cytest: error
--CompileError: Expected an option before `?.`, found `int`. The value can not be `none`: use `.`.
--
--@MainPath():2:6:
--r := n?.checked_add(1)
--     ^
--
