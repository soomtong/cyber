-- A `Func` can not hold a pinned closure.
a := 1
b := &a
f := fn() -> int => b.* + 2
var g Func[fn() -> int] = f

--cytest: error
--CompileError: Expected type `Func[fn() -> int]`, got `OpaqueFunc[fn() -> int]`. An `OpaqueFunc` can hold a pinned closure, which `Func[fn() -> int]` can not hold. Pass it to a `&OpaqueFunc[fn() -> int]` parameter.
--
--@MainPath():5:27:
--var g Func[fn() -> int] = f
--                          ^
--
