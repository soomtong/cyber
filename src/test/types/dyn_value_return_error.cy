type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn f(n int) -> Dyn[Shape]:
    return f(n)

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be a return type. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():11:16:
--fn f(n int) -> Dyn[Shape]:
--               ^~~~~~~~~~
--
