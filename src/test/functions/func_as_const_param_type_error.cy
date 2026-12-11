fn foo(a int) -> int:
    return a

type W[const F foo] struct:
    a int

w := W[foo]{a=3}

--cytest: error
--CompileError: Can not derive type from `foo`. Found `func`.
--
--@MainPath():4:16:
--type W[const F foo] struct:
--               ^~~
--@MainPath():4:1:
--type W[const F foo] struct:
--^~~~~~~~~~~~~~~~~~~~~~~~~~~
--
