fn show(a &Array[int]):
    suspend

a := Array[int]{}
scope |s|:
    s.start(show, {&a})
    a << 1

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():7:5:
--    a << 1
--    ^
--