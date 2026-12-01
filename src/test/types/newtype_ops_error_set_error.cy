type E error:
    case A

type W(E):
    with Ops[`+`]

_ = W{E.A}

--cytest: error
--CompileError: `with Ops` takes the operators of a number type, and `W` wraps `E`. Declare the operator as a method.
--
--@MainPath():5:10:
--    with Ops[`+`]
--         ^~~~~~~~
--@MainPath():4:1:
--type W(E):
--^~~~~~~~
--
