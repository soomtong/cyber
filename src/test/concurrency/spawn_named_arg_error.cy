-- A named argument in a `spawn` call has the same error as in other calls.
fn work(n int) -> int:
    return n * 2
t := spawn work(n: 2)
print(await t)

--cytest: error
--ParseError: Cyber has no named arguments. Pass `n` by position. A function with optional settings takes a struct with default field values, and the call passes `{n: ...}`.
--
--@MainPath():4:17:
--t := spawn work(n: 2)
--                ^
--
