type Q:
    a int
q := Heap[Q]{}

--cytest: error
--CompileError: `Heap` orders its elements with `<`, and `Q` has none. Declare ``fn (&Q) `<`(o &Q) -> bool``.
--
--core:3071:9:
--        meta.error('`Heap` orders its elements with `<`, and `' + name + '` has none. Declare ``' + decl + '``.')
--        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Heap[Q]` here:
--@MainPath():3:6:
--q := Heap[Q]{}
--     ^~~~~~~
--
