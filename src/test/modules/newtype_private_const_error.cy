use money 'test_mods/money.cy'

const C = money.Cents{5}

--cytest: error
--CompileError: Cannot access the private field `0` in `Cents`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():3:23:
--const C = money.Cents{5}
--                      ^
--
