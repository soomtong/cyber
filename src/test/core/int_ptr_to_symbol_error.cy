n := 5
var p Ptr[symbol] = &n
print(p.*)

--cytest: error
--CompileError: Expected type `Ptr[symbol]`, found `&int`.
--
--@MainPath():2:21:
--var p Ptr[symbol] = &n
--                    ^~
--