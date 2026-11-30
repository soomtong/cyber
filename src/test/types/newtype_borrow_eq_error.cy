type W(int):
    with Borrow[`==`]

--cytest: error
--CompileError: A newtype compares with `==` and `!=` without `Borrow`.
--
--@MainPath():2:17:
--    with Borrow[`==`]
--                ^~~~
--@MainPath():1:1:
--type W(int):
--^~~~~~~~~~
--
