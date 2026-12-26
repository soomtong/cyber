type Pt:
    x int
    y int

type Line:
    a Pt

const A = Line{a: {1, 2}}

--cytest: error
--CompileError: Expected an initializer with fields.
--
--@MainPath():8:19:
--const A = Line{a: {1, 2}}
--                  ^~~~~~
--
