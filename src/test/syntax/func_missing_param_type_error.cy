fn foo(a):
    pass

--cytest: error
--CompileError: Expected a type for the parameter.
--
--@MainPath():1:8:
--fn foo(a):
--       ^
--