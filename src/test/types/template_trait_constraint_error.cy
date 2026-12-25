type Box[T Copyable]:
    val T

b := Box[Array[int]]{val: {}}

--cytest: error
--CompileError: `Array[int]` does not implement `Copyable`, which the parameter requires.
--
--@MainPath():4:10:
--b := Box[Array[int]]{val: {}}
--         ^~~~~~~~~~
--
