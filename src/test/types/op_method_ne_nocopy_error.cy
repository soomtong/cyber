type R struct:
    with NoCopy
    id int

fn (R) `!=`(o R) -> []bool:
    return {self.id != o.id}

--cytest: error
--CompileError: The comparison operator `!=` must borrow its operands, since `R` can not be copied: `fn (&R) `!=`(o &R) -> []bool`.
--
--@MainPath():5:1:
--fn (R) `!=`(o R) -> []bool:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
