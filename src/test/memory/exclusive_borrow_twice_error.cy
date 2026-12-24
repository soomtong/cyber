a := Array[int]{1, 2, 3}
ex := &&a
ex2 := &&a
ex.append(4)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():3:8:
--ex2 := &&a
--       ^~~
--
