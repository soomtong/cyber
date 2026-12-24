-- A vector of borrows keeps what it borrows borrowed.
a := Array[int]{1, 2}
xs := [1]&int{&a[0]}
a << 4
print(xs[0].*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():4:1:
--a << 4
--^
--