-- A function that names itself as its return type. This crashed the compiler while the signature was resolving.
fn foo() -> foo:
    return 1

--cytest: error
--CompileError: Can not derive type from `foo`. Found `func`.
--
--@MainPath():2:13:
--fn foo() -> foo:
--            ^~~
--