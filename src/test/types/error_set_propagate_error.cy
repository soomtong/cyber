type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn parse(s str) -> ParseError!int:
    return error.Syntax

fn load(s str) -> FsError!int:
    return parse(s)!

--cytest: error
--CompileError: `!` would return `error.Syntax` from a function that returns `FsError!int`, and the error set `FsError` does not have it. Add it to `FsError`, or handle the error here with `!else` or `try`.
--
--@MainPath():12:12:
--    return parse(s)!
--           ^~~~~~~~~
--
