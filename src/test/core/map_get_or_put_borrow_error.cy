m := Map[str, int]{}
n := m.get_or_put('a', 0)
m['b'] = 1
n.* += 1

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `m`.
--
--@MainPath():3:1:
--m['b'] = 1
--^
--
