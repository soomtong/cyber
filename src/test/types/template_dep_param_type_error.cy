type Foo[T Any, const Value T] struct:
    a T

f := Foo[int, 10.0]{a: 123}

--cytest: error
--CompileError: Expected type `int`, found `float`.
--
--@MainPath():4:15:
--f := Foo[int, 10.0]{a: 123}
--              ^~~~
--