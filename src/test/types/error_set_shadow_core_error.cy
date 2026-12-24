type ParseIntError error:
    case Foo

fn f() -> ParseIntError!int:
    return int.parse('x')

--cytest: error
--CompileError: Expected `ParseIntError!int`, found `core.ParseIntError!int`. The error set `ParseIntError` does not have `error.InvalidCharacter` and `error.Overflow`. Add them to `ParseIntError`, or handle the error before with `!else`, `try` or `switch`.
--
--@MainPath():5:12:
--    return int.parse('x')
--           ^~~~~~~~~~~~~~
--
