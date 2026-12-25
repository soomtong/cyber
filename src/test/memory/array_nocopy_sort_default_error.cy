type R struct:
    with NoCopy
    id int

a := Array[R]{R{id: 2}, R{id: 1}}
a.sort()

--cytest: error
--CompileError: Expected `2` arguments, found `1`, when calling the function `fn sort(&Array[R], &OpaqueFunc[fn(&R, &R) -> bool]) -> void`.
--
--@MainPath():6:1:
--a.sort()
--^~~~~~~~
--
