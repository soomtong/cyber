type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn f(p Ptr[Dyn[Shape]]):
    x := p[0]

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be the element of a pointer. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():12:10:
--    x := p[0]
--         ^~~~
--
