type Foo[T type]:
    a int

fn (&Foo) foo():
    pass

--cytest: error
--CompileError: A method of a template must be declared for its instance `Foo[]`.
--
--@MainPath():4:1:
--fn (&Foo) foo():
--^~~~~~~~~~~~~~~~
--