a := Array[int]{1, 2}
for a |&e|:
    a << 3

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():3:5:
--    a << 3
--    ^
--
