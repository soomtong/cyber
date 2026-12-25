type Shape trait:
    fn area() -> float

type Sq:
    with Shape
    s float

fn (&Sq) area() -> float:
    return self.s * self.s

var a ^Dyn[Shape] = ^Sq{s: 1}
m := Map[str, ^Dyn[Shape]]{}
m['a'] = a
print(m == m)

--cytest: error
--CompileError: `^Dyn[Shape]` has no `==` operator.
--
--core:3862:12:
--        if self.vals[i] != o.vals[slot]:
--           ^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `HashMap[str, ^Dyn[Shape], fn(str) -> int, fn(str, str) -> bool]` here:
--core:3567:10:
--    base HashMap[K, V, AutoHash[K], AutoEq[K]]
--         ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
--While specializing `Map[str, ^Dyn[Shape]]` here:
--@MainPath():12:6:
--m := Map[str, ^Dyn[Shape]]{}
--     ^~~~~~~~~~~~~~~~~~~~~
--