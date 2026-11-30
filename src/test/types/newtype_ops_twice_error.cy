type W(int):
    with Ops[`+`, `+`]

--cytest: error
--CompileError: `+` is listed twice.
--
--@MainPath():2:19:
--    with Ops[`+`, `+`]
--                  ^~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
