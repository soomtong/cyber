use money 'test_mods/money.cy'

a := money.Cents.of(5).?
_ = a.0

--cytest: error
--CompileError: Can not access the private field `0` in `Cents`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():4:7:
--_ = a.0
--      ^
--
