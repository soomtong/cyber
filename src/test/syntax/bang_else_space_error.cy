fn fail() -> !int:
    return error.Bad

n := fail() ! else 0

--cytest: error
--ParseError: `!else` is written without a space: `res !else 0`. `f()! else` unwraps, and its `else` belongs to an `if` expression.
--
--@MainPath():4:15:
--n := fail() ! else 0
--              ^
--
