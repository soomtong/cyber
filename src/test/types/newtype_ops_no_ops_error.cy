type W(int):
    with Ops

--cytest: error
--CompileError: Expected the operators: `with Ops[`+`, `<`]`.
--
--@MainPath():2:10:
--    with Ops
--         ^~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
