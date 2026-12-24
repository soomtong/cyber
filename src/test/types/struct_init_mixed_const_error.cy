type A struct:
    x int
    y int

const a = A{3, y = 2}
print(a.x)

--cytest: error
--CompileError: Expected a key and a value.
--
--@MainPath():5:13:
--const a = A{3, y = 2}
--            ^
--
