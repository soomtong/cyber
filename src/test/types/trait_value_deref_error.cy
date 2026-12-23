type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn f(s Ptr[Dyn[Shape]]):
    t := s.*

--cytest: error
--CompileError: The type `Dyn[Shape]` has no size. It can not be read as a value. Use a reference `^Dyn[Shape]` or a borrow `&Dyn[Shape]`.
--
--@MainPath():12:10:
--    t := s.*
--         ^~~
--
