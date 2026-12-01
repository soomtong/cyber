-- A compile-time variable is not assigned, also not in a multiple assignment.
fn h() -> int:
    #a, b := 1, 2
    #a, b = b, a
    return a

print(h())

--cytest: error
--CompileError: A compile-time variable can not be assigned. Declare another one: `#b := ...`.
--
--@MainPath():4:5:
--    #a, b = b, a
--    ^~~~~~~~~~~~
--