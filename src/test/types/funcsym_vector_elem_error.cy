type Fn1 = fnsym(int) -> int

fn g(f [3]Fn1) -> int:
    return 1

--cytest: error
--CompileError: The type `funcsym(int) -> int` has no size. It can not be the element of a vector.
--
--@MainPath():3:8:
--fn g(f [3]Fn1) -> int:
--       ^~~~~~
--
