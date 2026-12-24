fn twice(n int) -> int:
    return n * 2

fn twice(s str) -> str:
    return s + s

g := twice

--cytest: error
--CompileError: `twice` names 2 overloaded functions, so it cannot be used as a value without a function type. Write the type to pick one: `var f fn(int) -> int = twice`.
--
--@MainPath():7:6:
--g := twice
--     ^~~~~
--
