use json

type Point:
    x int

fn load(src str) -> json.ParseError!Point:
    return json.decode(Point, src)!

--cytest: error
--CompileError: `!` would return `error.MissingField`, `error.Overflow`, `error.Type` and `error.UnknownField` from a function that returns `json.ParseError!Point`, but the error set `json.ParseError` does not have them. Declare the function with a union that has them, such as `json.Error!Point`, or map them to names of `json.ParseError` with `!else |err|`.
--
--@MainPath():7:12:
--    return json.decode(Point, src)!
--           ^~~~~~~~~~~~~~~~~~~~~~~~
--
