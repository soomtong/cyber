type Shape trait:
    fn area() -> float
var x ?Shape = none

--cytest: error
--CompileError: The type `Shape` has no size, so an option cannot hold it.
--
--@MainPath():3:7:
--var x ?Shape = none
--      ^~~~~~
--
