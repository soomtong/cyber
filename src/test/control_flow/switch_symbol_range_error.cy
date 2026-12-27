switch symbol.a:
    case 1..100: print('hit')
    else: print('miss')

--cytest: error
--CompileError: A range in a `case` only matches an integer.
--
--@MainPath():2:10:
--    case 1..100: print('hit')
--         ^~~~~~
--