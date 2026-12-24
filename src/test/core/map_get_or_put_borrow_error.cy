m := Map[str, int]{}
n := m.get_or_put('a', 0)
m['b'] = 1
n.* += 1

--cytest: error
--CompileError: This needs exclusive access to `m`, but another borrow of it is alive.
--
--@MainPath():3:1:
--m['b'] = 1
--^
--
