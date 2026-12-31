-- Cyber has no named arguments. The error points at an options struct.
fn dist(a int, b int) -> int:
    return a - b
print(dist(3, b: 1))

--cytest: error
--CompileError: Cyber has no named arguments. Pass `b` by position. A function with optional settings takes a struct with default field values, and the call passes `{b: ...}`.
--
--@MainPath():4:15:
--print(dist(3, b: 1))
--              ^~~~
--
