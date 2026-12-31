-- A named argument in a compile-time call has the same error as at run time.
fn dist(a int, b int) -> int:
    return a - b
const K = dist(3, b: 1)
print(K)

--cytest: error
--CompileError: Cyber has no named arguments. Pass `b` by position. A function with optional settings takes a struct with default field values, and the call passes `{b: ...}`.
--
--@MainPath():4:19:
--const K = dist(3, b: 1)
--                  ^~~~
--
