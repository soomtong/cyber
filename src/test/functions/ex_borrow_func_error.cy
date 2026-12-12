fn one(n int) -> int:
    return n

a := &&one

--cytest: error
--CompileError: Cannot exclusively borrow the function `one`. A function is already a value: `f := one`.
--
--@MainPath():4:8:
--a := &&one
--       ^~~
--
