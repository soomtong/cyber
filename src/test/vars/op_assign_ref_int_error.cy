n := ^int(1)
n += 2

--cytest: error
--CompileError: Cannot use `+` on `^int`. To change the value that `n` points to, write `n.* += ...`.
--
--@MainPath():2:1:
--n += 2
--^~~~~~
--