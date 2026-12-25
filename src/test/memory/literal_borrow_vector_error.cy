-- The elements of a vector are checked like the fields of a struct (N-217).
type It:
    s str

xs := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
i := 0
v := [2]&&[]It{&&xs[0], &&xs[i]}

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow in one value when both can point to the same place in `xs`.
--
--@MainPath():7:25:
--v := [2]&&[]It{&&xs[0], &&xs[i]}
--                        ^~~~~~~
--
