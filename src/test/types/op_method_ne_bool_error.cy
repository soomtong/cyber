type P:
    x int

fn (P) `!=`(o P) -> bool:
    return self.x != o.x

print(P{x: 1} != P{x: 2})

--cytest: error
--CompileError: `!=` is the negation of `==` when `==` returns `bool`. Declare `!=` only for an `==` that returns another type.
--
--@MainPath():4:1:
--fn (P) `!=`(o P) -> bool:
--^~~~~~~~~~~~~~~~~~~~~~~~~
--
