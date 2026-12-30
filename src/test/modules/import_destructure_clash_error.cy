use { pick } from 'test_mods/destructure.cy'

fn pick(a str):
    pass

--cytest: error
--CompileError: `pick` has already been declared as a `use_alias`.
--
--@MainPath():3:1:
--fn pick(a str):
--^~~~~~~~~~~~~~~
--First declared at:
--@MainPath():1:7:
--use { pick } from 'test_mods/destructure.cy'
--      ^~~~
--
