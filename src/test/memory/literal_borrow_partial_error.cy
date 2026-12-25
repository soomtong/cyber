-- The elements of a partial vector are checked like the fields of a struct (N-217).
type It:
    s str

xs := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
v := [..2]&&[]It{&&xs[0], &&xs[0]}

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow of the same place in one value.
--
--@MainPath():6:27:
--v := [..2]&&[]It{&&xs[0], &&xs[0]}
--                          ^~~~~~~
--
