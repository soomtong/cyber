fn foo(a int) -> int:
    return a

type W[const F foo] struct:
    a int

w := W[foo]{a: 3}

--cytest: error
--CompileError: Expected a type, but `foo` is a `func`.
--
--@MainPath():4:16:
--type W[const F foo] struct:
--               ^~~
--@MainPath():4:1:
--type W[const F foo] struct:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
