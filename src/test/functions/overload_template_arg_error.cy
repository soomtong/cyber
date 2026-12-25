fn twice(n int) -> int:
    return n * 2
fn twice(s str) -> str:
    return s + s

type Foo[const FN fnsym(float) -> float]:
    a int

f := Foo[twice]{a: 1}

--cytest: error
--CompileError: `twice` names 2 overloaded functions, but not exactly one of them has the signature `fn(float) -> float`.
--
--@MainPath():9:10:
--f := Foo[twice]{a: 1}
--         ^~~~~
--
