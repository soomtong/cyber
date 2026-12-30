-- A local constant of the type `type`: a type alias is not declared in a body, so there is no hint (N-280).
fn main():
    const T type = int
    var x T = 1
    print(x)

--cytest: error
--CompileError: A constant cannot have the type `type`.
--
--@MainPath():3:13:
--    const T type = int
--            ^~~~
--
