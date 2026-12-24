-- A lambda has no type without a function type to take its parameter types from.
fn id(x %T) -> T:
    return x

print(id(|x| x + 1))

--cytest: error
--CompileError: Cannot infer the function type. Declare the function with `fn`.
--
--@MainPath():5:10:
--print(id(|x| x + 1))
--         ^~~~~~~~~
--