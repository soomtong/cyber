-- A `for` capture that is stored keeps every owner of the vector borrowed.
a := Array[int]{1, 2}
x := 7
var r &int = &x
if true:
    xs := [2]&int{&x, &a[0]}
    for xs |p|:
        r = p
a << 4
print(r.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():9:1:
--a << 4
--^
--