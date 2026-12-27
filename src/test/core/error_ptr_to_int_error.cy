x := error.Foo
var p Ptr[int] = *x
print(p.*)

--cytest: error
--CompileError: Expected type `Ptr[int]`, found `Ptr[error]`.
--
--@MainPath():2:18:
--var p Ptr[int] = *x
--                 ^~
--