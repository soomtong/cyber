type R struct:
    with NoCopy
    id int

a := Array[R]{R{id=1}}
for a |r|:
    pass

--cytest: error
--CompileError: `R` can not be copied into `r` (`NoCopy`). Borrow each element instead: write `&r` in the capture.
--
--@MainPath():6:8:
--for a |r|:
--       ^
--
