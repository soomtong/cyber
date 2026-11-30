type W(int):
    with Borrow[`+`, `+`]

--cytest: error
--CompileError: `+` is borrowed twice.
--
--@MainPath():2:22:
--    with Borrow[`+`, `+`]
--                     ^~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
