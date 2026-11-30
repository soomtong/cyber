type W(int):
    with Borrow[`$`]

--cytest: error
--CompileError: `$` can not be borrowed. `Borrow` takes the arithmetic, bitwise and ordering operators: `+ - * / % ** && || ~ << >> < <= > >=`.
--
--@MainPath():2:17:
--    with Borrow[`$`]
--                ^~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
