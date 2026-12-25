type V:
    d []float

fn (&V) `==`(o &V) -> []bool:
    return {false}

v := V{d: {1.0}}
print(v != v)

--cytest: error
--CompileError: `!=` negates `==`, which returns `[]bool` here, not `bool`. Declare a `!=` method for the type of the left operand.
--
--@MainPath():8:7:
--print(v != v)
--      ^~~~~~
--
