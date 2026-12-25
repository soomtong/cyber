type B:
    x Any

b := B{x: 1}

--cytest: error
--CompileError: The type `Any` has no size. It cannot be the type of a field.
--
--@MainPath():1:1:
--type B:
--^~~~~~~
--
