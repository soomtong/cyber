type U cunion:
    case w i64
    case b byte

fn same(a U, b U) -> bool:
    return a == b
print(same(U.w(1), U.w(1)))

--cytest: error
--CompileError: `U` has no `==` operator.
--
--@MainPath():6:12:
--    return a == b
--           ^~~~~~
--
