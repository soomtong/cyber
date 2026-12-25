-- An `if` expression can give the place that another part of the literal borrows exclusively (N-217).
type It:
    s str

type Both:
    o &It
    p &&[]It

xs := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
d := It{s: 'd'}
c := true
b := Both{o: if (c) &xs[0][0] else &d, p: &&xs[0]}

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow in one value when both can point to the same place in `xs`.
--
--@MainPath():12:43:
--b := Both{o: if (c) &xs[0][0] else &d, p: &&xs[0]}
--                                          ^~~~~~~
--
