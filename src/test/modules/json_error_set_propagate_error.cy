use json

type Point:
    x int

fn load(src str) -> json.ParseError!Point:
    return json.decode(Point, src)!

--cytest: error
--CompileError: `!` would return `error.MissingField`, `error.Overflow` and `error.Type` from a function that returns `ParseError!Point`, and the error set `ParseError` does not have them. Add them to `ParseError`, or handle the error here with `!else` or `try`.
--
--@MainPath():7:12:
--    return json.decode(Point, src)!
--           ^~~~~~~~~~~~~~~~~~~~~~~~
--
