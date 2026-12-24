fn n(%N int, x int) -> int:
    return N
fn n(a bool, x ?int) -> int:
    return 100

n('ab', 4)

--cytest: error
--CompileError: Expected type `int`, found `EvalStr`.
--
--@MainPath():6:3:
--n('ab', 4)
--  ^~~~
--
