type Acc:
    items []int

fn (&&Acc) add(n int):
    self.items.append(n)

acc := Acc{items={7}}
f := fn() -> int:
    r := &acc.items[0]
    acc.add(1)
    return r.*

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `acc`.
--
--@MainPath():10:5:
--    acc.add(1)
--    ^~~
--