type Name(str):
    with Ops[`+`]

_ = Name{'a'}

--cytest: error
--CompileError: `with Ops` takes the operators of a number type, and `Name` wraps `str`. Declare the operator as a method.
--
--@MainPath():2:10:
--    with Ops[`+`]
--         ^~~~~~~~
--@MainPath():1:1:
--type Name(str):
--^~~~~~~~~~~~~
--
