m := Map[str, []int]{}
m['a'] = {1}
r := &m['a']
m.remove('a')
print(r.len())

--cytest: error
--CompileError: This needs exclusive access to `m`, but another borrow of it is alive.
--
--@MainPath():4:1:
--m.remove('a')
--^
--
