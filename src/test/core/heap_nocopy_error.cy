q := Heap[Array[int]]{}

--cytest: error
--CompileError: `Heap` needs elements that can be copied, and `Array[int]` is `NoCopy`.
--
--core:3183:9:
--        meta.error('`Heap` needs elements that can be copied, and `' + type.name(T) + '` is `NoCopy`.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Heap[Array[int]]` here:
--@MainPath():1:6:
--q := Heap[Array[int]]{}
--     ^~~~~~~~~~~~~~~~
--
