type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

f := fn(s Dyn[Shape]) -> int => 1

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:11:
--f := fn(s Dyn[Shape]) -> int => 1
--          ^~~~~~~~~~
--
