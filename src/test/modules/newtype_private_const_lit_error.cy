use money 'test_mods/money.cy'

type Price:
    c money.Cents

const P = Price{c: {5}}

--cytest: error
--CompileError: Cannot access the private field `0` in `Cents`. A symbol declared with `-` is only visible to the module that declares it.
--
--@MainPath():6:21:
--const P = Price{c: {5}}
--                    ^
--
