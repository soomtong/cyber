use p 'test_mods/priv.cy'
var e p.Email = {'nope'}

--cytest: error
--CompileError: Can not access the private field `v` in `Email`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():2:18:
--var e p.Email = {'nope'}
--                 ^~~~~~
--
