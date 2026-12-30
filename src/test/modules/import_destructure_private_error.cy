use { secret } from 'test_mods/priv.cy'

--cytest: error
--CompileError: Cannot access the private symbol `secret` in `priv`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():1:7:
--use { secret } from 'test_mods/priv.cy'
--      ^~~~~~
--
