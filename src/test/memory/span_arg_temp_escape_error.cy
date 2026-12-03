fn keep(scope xs [&]str) -> scope [&]str:
    return xs

fn mk() -> []str:
    return {'a'}

k := keep(mk())

--cytest: error
--CompileError: Cannot assign to local `k` with a value that has a shorter lifetime.
--
--@MainPath():7:6:
--k := keep(mk())
--     ^~~~~~~~~~
--