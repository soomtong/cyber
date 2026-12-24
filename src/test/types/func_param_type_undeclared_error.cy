fn foo(a Vec2):
    pass

--cytest: error
--CompileError: Cannot find the symbol `Vec2`.
--
--@MainPath():1:10:
--fn foo(a Vec2):
--         ^~~~
--