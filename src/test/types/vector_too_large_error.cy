var a [70000]int = undef
print(1)

--cytest: error
--CompileError: The type `[70000]int` is too large: 560000 bytes. A value can be at most 65535 bytes. Keep large data in a slice (`[]T`).
--
--@MainPath():1:7:
--var a [70000]int = undef
--      ^~~~~~~~~~
--
