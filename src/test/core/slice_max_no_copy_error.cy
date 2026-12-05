aa := Array[Array[int]]{}
aa.append(Array[int]{1})
print(aa.max_by_key(|a| a.len()))

--cytest: error
--CompileError: `max_by_key` returns a copy of an element, and the element type `Array[int]` can not be copied.
--
--core:2319:5:
--    meta.error('`max_by_key` returns a copy of an element, and the element type `' + type.name(T) + '` can not be copied.')
--    ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `[&]Array[int].max_by_key[int]` here:
--core:2965:12:
--    return self[0..].max_by_key(key)
--           ^~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Array[Array[int]].max_by_key[int]` here:
--@MainPath():3:7:
--print(aa.max_by_key(|a| a.len()))
--      ^~~~~~~~~~~~~~~~~~~~~~~~~~
--
