use { Limit } 'test_mods/destructure.cy'

--cytest: error
--ParseError: Expected `from` and a module in quotes, such as `use { cos } from 'math'`.
--
--@MainPath():1:15:
--use { Limit } 'test_mods/destructure.cy'
--              ^
--
