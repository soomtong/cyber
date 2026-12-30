use { pick, nope } from 'test_mods/destructure.cy'

--cytest: error
--CompileError: Cannot find the symbol `nope` in `destructure`.
--
--@MainPath():1:13:
--use { pick, nope } from 'test_mods/destructure.cy'
--            ^~~~
--
