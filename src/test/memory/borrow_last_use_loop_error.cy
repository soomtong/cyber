-- A borrow that a loop names after the resize lives through the whole loop.
a := Array[int]{1, 2, 3}
elem := &a[2]
for 0..2 |i|:
    a << 4
    print(elem.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():5:5:
--    a << 4
--    ^
--