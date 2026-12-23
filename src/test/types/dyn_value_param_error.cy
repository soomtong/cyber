type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn f(s Dyn[Shape]) -> int:
    return 1

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be the type of a parameter. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:8:
--fn f(s Dyn[Shape]) -> int:
--       ^~~~~~~~~~
--
