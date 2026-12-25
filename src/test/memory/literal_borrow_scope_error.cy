-- A `scope` call can return any place of its argument (N-217).
type It:
    s str

type Both:
    o &It
    p &&[]It

fn at(scope xs &[][]It) -> scope &It:
    return &xs.*[0][0]

xs := [][]It{{It{s: 'a'}}, {It{s: 'b'}}}
b := Both{o: at(&xs), p: &&xs[1]}

--cytest: error
--CompileError: Cannot keep an exclusive borrow and another borrow in one value when both can point to the same place in `xs`.
--
--@MainPath():13:26:
--b := Both{o: at(&xs), p: &&xs[1]}
--                         ^~~~~~~
--
