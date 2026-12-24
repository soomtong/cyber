fn foo() -> int:
    return 1

fn g(x foo) -> int:
    return 1

--cytest: error
--CompileError: Expected a type, but `foo` is a `func`.
--
--@MainPath():4:8:
--fn g(x foo) -> int:
--       ^~~
--
