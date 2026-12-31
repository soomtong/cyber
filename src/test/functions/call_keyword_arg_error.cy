-- Python's keyword argument has the error of a named argument.
fn f(a int) -> int:
    return a
print(f(a=1))

--cytest: error
--ParseError: Cyber has no named arguments. Pass `a` by position. A function with optional settings takes a struct with default field values, and the call passes `{a: ...}`.
--
--@MainPath():4:9:
--print(f(a=1))
--        ^
--
