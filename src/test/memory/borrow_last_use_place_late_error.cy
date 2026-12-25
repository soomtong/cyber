-- A container that gets a borrow of another container after it is made (`g.p = &w` of `g := G{p: none}`) keeps that
-- container from ending after its last use, so the borrows that it gets later (`w.q = &a[0]`) stay.
type W:
    x int
    q &int

type G:
    p ?&W

fn run():
    y := 5
    a := Array[int]{1, 2}
    var w W = W{x: 42, q: &y}
    var g G = G{p: none}
    g.p = &w
    w.q = &a[0]
    print(w.x)
    a << 3
    print(g.p.?.q.*)

run()

--cytest: error
--CompileError: This needs exclusive access to `a`, but another borrow of it is alive.
--
--@MainPath():18:5:
--    a << 3
--    ^
--