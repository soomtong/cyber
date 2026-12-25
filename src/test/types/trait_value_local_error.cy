type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

var s Shape = Sq{w: 1}

--cytest: error
--CompileError: The trait `Shape` is not the type of a value. It cannot be the type of a variable. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:7:
--var s Shape = Sq{w: 1}
--      ^~~~~
--
