r := int.parse('12')?.checked_add(1)

--cytest: error
--CompileError: Expected an option before `?.`, found `ParseIntError!int`. Unwrap a result with `!` (`f()!.x`), or give it a default with `!else`.
--
--@MainPath():1:6:
--r := int.parse('12')?.checked_add(1)
--     ^~~~~~~~~~~~~~~
--
