-- A lambda that captures an `OpaqueFunc` is a pinned closure too.
a := 1
b := &a
g := fn() -> int => b.* + 1
var h fn() -> int = fn() -> int => g()

--cytest: error
--CompileError: Expected type `fn() -> int`, found `OpaqueFunc[fn() -> int]`. The lambda captures the `OpaqueFunc` `g`, so it is a pinned closure too, which `fn() -> int` cannot hold. Pass it to a `&OpaqueFunc[fn() -> int]` parameter.
--
--@MainPath():5:26:
--var h fn() -> int = fn() -> int => g()
--                         ^~~~~~~~~~~~~
--
