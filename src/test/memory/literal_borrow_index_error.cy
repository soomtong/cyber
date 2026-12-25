-- Two elements of one list whose indexes can be equal (N-217).
type It:
    s str

type Both:
    o &It
    p &&[]It

xs := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
i := 0
b := Both{o: &xs[0][0], p: &&xs[i]}

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow in one value when both can point to the same place in `xs`.
--
--@MainPath():11:28:
--b := Both{o: &xs[0][0], p: &&xs[i]}
--                           ^~~~~~~
--
