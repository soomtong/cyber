x := 53
switch x:
    case error.Foo: print('hit')
    else: print('miss')

--cytest: error
--CompileError: Expected type `int`, found `error`.
--
--@MainPath():3:10:
--    case error.Foo: print('hit')
--         ^~~~~~~~~
--