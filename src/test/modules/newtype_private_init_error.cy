use money 'test_mods/money.cy'

_ = money.Cents{5}

--cytest: error
--CompileError: Can not access the private field `0` in `Cents`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():3:17:
--_ = money.Cents{5}
--                ^
--
