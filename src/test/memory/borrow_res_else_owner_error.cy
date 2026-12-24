-- The result of `!else` can give the borrow.
fn first(scope a &Array[int]) -> scope !&int:
    return &a[0]

y := 7
a := Array[int]{1, 2, 3}
e := first(&a) !else &y
a << 4
print(e.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():8:1:
--a << 4
--^
--