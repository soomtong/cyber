type Box[T Any] const:
    return T

fn (&Box[]) m() -> int:
    return 1

--cytest: error
--CompileError: `m` can not be declared for `Box`: a method can not be declared for a `type Box[...] const:` template yet.
--
--@MainPath():4:6:
--fn (&Box[]) m() -> int:
--     ^~~~~
--
