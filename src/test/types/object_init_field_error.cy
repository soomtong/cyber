type S:
    a float

fn foo():
    return 123

s := ^S{a: false}

--cytest: error
--CompileError: Expected type `float`, found `bool`.
--
--@MainPath():7:12:
--s := ^S{a: false}
--           ^~~~~
--