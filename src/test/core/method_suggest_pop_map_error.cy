m := Map[str, int]{}
m.pop()

--cytest: error
--CompileError: Can not find the symbol `pop` in `Map[str, int]`.
--
--@MainPath():2:3:
--m.pop()
--  ^~~
--
