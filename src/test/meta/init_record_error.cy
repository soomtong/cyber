type Foo:
    a int

fn (&Foo) @init_record(pairs []Pair[str, Object]):
    pass

f := Foo{123, 234}

--cytest: error
--CompileError: Expected an initializer with fields.
--
--@MainPath():7:9:
--f := Foo{123, 234}
--        ^~~~~~~~~~
--