use { Vec2 } from 'test_mods/destructure.cy'

--cytest: error
--CompileError: Cannot import `Vec2` from `destructure`. The module only has it from a `use`. Import it from the module that declares it.
--
--@MainPath():1:7:
--use { Vec2 } from 'test_mods/destructure.cy'
--      ^~~~
--
