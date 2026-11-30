type W(int):
    with Borrow

--cytest: error
--CompileError: Expected the operators to borrow: `with Borrow[`+`, `<`]`.
--
--@MainPath():2:10:
--    with Borrow
--         ^~~~~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
