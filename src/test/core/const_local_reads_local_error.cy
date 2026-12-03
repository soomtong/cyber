fn twice(n int) -> int:
    const K = n * 2
    return K

print(twice(1))

--cytest: error
--CompileError: The constant `K` is known at compile time, so it can not read the local `n`. Declare it with `K := ...`.
--
--@MainPath():2:15:
--    const K = n * 2
--              ^
--