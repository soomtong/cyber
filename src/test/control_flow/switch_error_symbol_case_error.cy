switch error.Foo:
    case symbol.Foo: print('hit')
    else: print('miss')

--cytest: error
--CompileError: Expected type `error`, found `symbol`.
--
--@MainPath():2:10:
--    case symbol.Foo: print('hit')
--         ^~~~~~~~~~
--