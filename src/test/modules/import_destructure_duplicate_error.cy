use { Limit, Limit } from 'test_mods/destructure.cy'

--cytest: error
--CompileError: `Limit` has already been declared as a `use_alias`.
--
--@MainPath():1:14:
--use { Limit, Limit } from 'test_mods/destructure.cy'
--             ^~~~~
--First declared at:
--@MainPath():1:7:
--use { Limit, Limit } from 'test_mods/destructure.cy'
--      ^~~~~
--
