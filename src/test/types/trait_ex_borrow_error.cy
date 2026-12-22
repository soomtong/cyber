type Shape trait:
    fn area() -> int

type Sq:
    with Shape
    w int

fn (&Sq) area() -> int:
    return self.w

fn f(s &&Shape):
    pass

--cytest: error
--CompileError: The trait `Shape` is not the type of a value. It can not be borrowed with `&&`. Use a borrow `&Dyn[Shape]`.
--
--core:6628:1:
--#[bind]
--^~~~~~~
--While specializing `&&Shape` here:
--@MainPath():11:8:
--fn f(s &&Shape):
--       ^~~~~~~
--
