-- `math.random` moved to the `random` module.
use math
print(math.random())

--cytest: error
--CompileError: Cannot find the symbol `random` in `math`. Use `random.float` from `use random`.
--
--@MainPath():3:12:
--print(math.random())
--           ^~~~~~
--