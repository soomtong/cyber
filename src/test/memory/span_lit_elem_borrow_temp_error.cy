fn main():
    nn := [&][&]int{{11, 22}, {33}}
    print(nn[0][0])

--cytest: error
--CompileError: An element of a `[&]T` literal kept in a local can not borrow from a temporary value. Keep the value in a local first.
--
--@MainPath():2:21:
--    nn := [&][&]int{{11, 22}, {33}}
--                    ^~~~~~~~
--
