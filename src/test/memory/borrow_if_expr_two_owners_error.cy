-- A borrow from one of two owners is a borrow of both.
y := 7
a := Array[int]{1, 2, 3}
c := false
e := if (c) &y else &a[0]
a << 4
print(e.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():6:1:
--a << 4
--^
--