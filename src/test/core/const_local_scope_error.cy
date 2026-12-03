fn f(flag bool) -> int:
    if flag:
        const K = 1
    return K

print(f(true))

--cytest: error
--CompileError: Undeclared variable `K`.
--
--@MainPath():4:12:
--    return K
--           ^
--