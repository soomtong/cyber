type Node:
    value int

fn (Ptr[Node]) @index(i int) -> int:
    return self.value + i

--cytest: error
--CompileError: `@index` can not be declared for a pointer receiver `Ptr[Node]`: a pointer has its own operators and indexing. Declare it for a borrow of the type.
--
--@MainPath():4:5:
--fn (Ptr[Node]) @index(i int) -> int:
--    ^~~~~~~~~
--
