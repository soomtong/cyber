m := Map[str, []int]{}
m['a'] = {1}
r := &m['a']
m.remove('a')
print(r.len())

--cytest: error
--CompileError: Expected exclusive access. There is another active borrow to `m`.
--
--@MainPath():4:1:
--m.remove('a')
--^
--
