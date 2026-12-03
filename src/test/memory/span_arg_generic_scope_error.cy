fn keep(scope xs [&]%T) -> scope [&]T:
    return xs

fn mk() -> []str:
    return {'a'}

-- The result of a generic `scope` return lives as long as its argument.
s := keep(mk())

--cytest: error
--CompileError: Cannot assign to local `s` with a value that has a shorter lifetime.
--
--@MainPath():8:6:
--s := keep(mk())
--     ^~~~~~~~~~
--