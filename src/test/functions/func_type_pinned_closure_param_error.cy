-- A lambda that captures a borrow is a pinned closure: only `&OpaqueFunc` takes it.
fn apply(g fn() -> int) -> int:
    return g()

a := 1
b := &a
print(apply(fn() -> int => b.* + 2))

--cytest: error
--CompileError: Expected argument `fn() -> int`, found `OpaqueFunc[fn() -> int]`, when calling `fn apply(fn() -> int) -> int`. The lambda captures the borrow `b`, so it is a pinned closure, which `fn() -> int` can not hold. Declare the parameter as `&OpaqueFunc[fn() -> int]`.
--
--@MainPath():7:18:
--print(apply(fn() -> int => b.* + 2))
--                 ^~~~~~~~~~~~~~~~~
--
