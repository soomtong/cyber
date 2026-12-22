type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn (&Dyn[Shape]) twice() -> int:
    return self.area() * 2

--cytest: error
--CompileError: `twice` can not be declared for `Dyn[Shape]`. Declare a default method in the trait, or a function that takes a `&Dyn[Shape]`.
--
--@MainPath():11:6:
--fn (&Dyn[Shape]) twice() -> int:
--     ^~~~~~~~~~
--
