type Foo[T type]:
    a T

fn Foo[] :: bar(self):
    pass

Foo.bar()

--cytest: error
--CompileError: The function `bar` belongs to the instances of a template. Expand the template first.
--
--@MainPath():7:5:
--Foo.bar()
--    ^~~
--