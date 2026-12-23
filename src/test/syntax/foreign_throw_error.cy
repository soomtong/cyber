-- `throw` of older Cyber says the Cyber form, before the `error` keyword too.
fn f() -> !int:
    throw error.Bad

--cytest: error
--ParseError: Cyber has no `throw`. Return a failure with `return error.Name` from a function that returns `!T`.
--
--@MainPath():3:5:
--    throw error.Bad
--    ^
--
