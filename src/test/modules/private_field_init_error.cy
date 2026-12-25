use p 'test_mods/priv.cy'
_ = p.Info{a: 1, b: 2}

--cytest: error
--CompileError: Cannot access the private field `b` in `Info`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():2:18:
--_ = p.Info{a: 1, b: 2}
--                 ^
--
