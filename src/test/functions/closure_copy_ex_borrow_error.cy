type Acc:
    items []int

fn (&&Acc) add(n int):
    self.items.append(n)

acc := Acc{items: {7}}
f := fn() -> int:
    r := &acc.items[0]
    acc.add(1)
    return r.*

--cytest: error
--CompileError: This needs exclusive access to `acc`, but another borrow of it is alive.
--
--@MainPath():10:5:
--    acc.add(1)
--    ^~~
--