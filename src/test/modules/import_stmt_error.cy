use a './test_mods/stmt_error.cy'

--cytest: error
--CompileError: A module that is imported cannot have statements at the top level.
--
--@AbsPath(src/test/modules/test_mods/stmt_error.cy):1:1:
--print(123)
--^~~~~~~~~~
--