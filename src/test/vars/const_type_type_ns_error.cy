-- A constant of the type `type` in a type's namespace names the alias with its parent (N-280).
type Box:
    a int

const Box::T type = int

fn main():
    var x Box.T = 1
    print(x)

--cytest: error
--CompileError: A constant cannot have the type `type`. Declare a type alias: `type Box::T = ...`.
--
--@MainPath():5:14:
--const Box::T type = int
--             ^~~~
--
