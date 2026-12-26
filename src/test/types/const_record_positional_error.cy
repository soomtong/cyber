type Pt:
    x int
    y int

const A = Pt{1, 2}

--cytest: error
--CompileError: Expected an initializer with fields.
--
--@MainPath():5:13:
--const A = Pt{1, 2}
--            ^~~~~~
--
