type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

global g Dyn[Shape] = Sq{w: 1}

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It cannot be the type of a variable. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:10:
--global g Dyn[Shape] = Sq{w: 1}
--         ^~~~~~~~~~
--
