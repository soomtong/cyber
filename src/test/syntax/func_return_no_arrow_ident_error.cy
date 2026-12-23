-- A return type without `->` says the fix, also for a plain type.
fn f() int:
    return 1

--cytest: error
--ParseError: A return type comes after `->`: write `-> int:`.
--
--@MainPath():2:8:
--fn f() int:
--       ^
--
