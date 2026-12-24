use p 'test_mods/priv.cy'
_ = p.Email{'nope'}

--cytest: error
--CompileError: Cannot access the private field `v` in `Email`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():2:13:
--_ = p.Email{'nope'}
--            ^~~~~~
--
