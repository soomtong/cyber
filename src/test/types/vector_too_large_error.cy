var a [70000]int = undef
print(1)

--cytest: error
--CompileError: The type `[70000]int` is too large: it has 560000 bytes, and a value can have at most 65535. Keep large data in a slice (`[]T`).
--
--@MainPath():1:7:
--var a [70000]int = undef
--      ^~~~~~~~~~
--
