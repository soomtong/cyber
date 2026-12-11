fn foo() -> int:
    return 1

fn g(x foo) -> int:
    return 1

--cytest: error
--CompileError: Can not derive type from `foo`. Found `func`.
--
--@MainPath():4:8:
--fn g(x foo) -> int:
--       ^~~
--
