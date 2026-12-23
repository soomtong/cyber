type Box[T Any]:
    x T

fn (&Box[int]) get() -> int:
    return self.x

--cytest: error
--CompileError: `get` can not be declared for `Box[int]`, a single instance of a template. Declare it for all of them with `Box[]`.
--
--@MainPath():4:6:
--fn (&Box[int]) get() -> int:
--     ^~~~~~~~
--
