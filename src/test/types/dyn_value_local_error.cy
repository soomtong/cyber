type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

var s Dyn[Shape] = undef

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be the type of a variable. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:7:
--var s Dyn[Shape] = undef
--      ^~~~~~~~~~
--
