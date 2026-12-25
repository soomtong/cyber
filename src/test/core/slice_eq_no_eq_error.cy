type Shape trait:
    fn area() -> float

type Sq:
    with Shape
    s float

fn (&Sq) area() -> float:
    return self.s * self.s

var a ^Dyn[Shape] = ^Sq{s: 1}
var xs []^Dyn[Shape] = {a}
print(xs == xs)

--cytest: error
--CompileError: `^Dyn[Shape]` has no `==` operator.
--
--core:2399:12:
--        if a[i] != b[i]:
--           ^~~~~~~~~~~~
--While specializing `[&]^Dyn[Shape]` here:
--core:2213:24:
--    fn span() -> scope [&]T
--                       ^~~~
--While specializing `AsSpan[^Dyn[Shape]]` here:
--core:1571:10:
--    with AsSpan[T]
--         ^~~~~~~~~
--While specializing `[]^Dyn[Shape]` here:
--@MainPath():12:8:
--var xs []^Dyn[Shape] = {a}
--       ^~~~~~~~~~~~~
--
