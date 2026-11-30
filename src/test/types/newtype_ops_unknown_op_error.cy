type W(int):
    with Ops[`$`]

--cytest: error
--CompileError: `$` is not an operator of `Ops`, which takes the arithmetic, bitwise and ordering operators: `+ - * / % ** && || ~ << >> < <= > >=`.
--
--@MainPath():2:14:
--    with Ops[`$`]
--             ^~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
