type S struct:
    a [4096]int
    b [4096]int

var s S = undef
print(1)

--cytest: error
--CompileError: The type `S` is too large: 65536 bytes. A value can be at most 65535 bytes. Keep large data in a slice (`[]T`).
--
--@MainPath():1:1:
--type S struct:
--^~~~~~~~~~~~~~
--
