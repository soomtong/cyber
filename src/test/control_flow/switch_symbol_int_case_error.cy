switch symbol.a:
    case 54: print('hit')
    else: print('miss')

--cytest: error
--CompileError: Expected type `symbol`, found `int`.
--
--@MainPath():2:10:
--    case 54: print('hit')
--         ^~
--