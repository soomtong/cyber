type Name(str):
    with Borrow[`+`]

_ = Name{'a'}

--cytest: error
--CompileError: `with Borrow` takes the operators of a number type, and `Name` wraps `str`. Declare the operator as a method.
--
--@MainPath():2:10:
--    with Borrow[`+`]
--         ^~~~~~~~~~~
--@MainPath():1:1:
--type Name(str):
--^~~~~~~~~~~~~
--
