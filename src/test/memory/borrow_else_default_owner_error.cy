-- The default of `?else` can give the borrow.
a := Array[int]{1, 2, 3}
var o ?&int = none
e := o ?else &a[0]
a << 4
print(e.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():5:1:
--a << 4
--^
--