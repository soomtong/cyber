-- A borrow that is stored through a borrow keeps its owner borrowed.
fn run():
    y := 5
    a := Array[int]{1, 2}
    var r &int = &y
    pp := &r
    pp.* = &a[0]
    a << 4
    print(r.*)

run()

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():8:5:
--    a << 4
--    ^
--
