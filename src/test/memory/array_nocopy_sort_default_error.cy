type R struct:
    with NoCopy
    id int

fn (&R) `<`(o &R) -> bool:
    return self.id < o.id

a := Array[R]{R{id=2}, R{id=1}}
a.sort()

--cytest: error
--CompileError: Expected `2` arguments, found `1`, when calling the function `fn sort(&Array[R], &OpaqueFunc[fn(&R, &R) -> bool]) -> void`.
--
--@MainPath():9:1:
--a.sort()
--^~~~~~~~
--
