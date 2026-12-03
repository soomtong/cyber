fn f() -> int:
    k := 1
    const k = 2
    return k

print(f())

--cytest: error
--CompileError: `k` is already a local variable.
--
--@MainPath():3:11:
--    const k = 2
--          ^
--