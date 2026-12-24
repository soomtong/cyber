-- A borrow that a `switch` expression gives borrows from the owner of its case.
a := Array[int]{1, 2, 3}
x := 1
e := switch x:
    case 1 => &a[0]
    else => &a[1]
a << 4
print(e.*)

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():7:1:
--a << 4
--^
--