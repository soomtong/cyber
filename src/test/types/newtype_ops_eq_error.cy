type W(int):
    with Ops[`==`]

--cytest: error
--CompileError: A newtype compares with `==` and `!=` without `Ops`.
--
--@MainPath():2:14:
--    with Ops[`==`]
--             ^~~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
