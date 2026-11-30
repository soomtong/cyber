type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn load(s str) -> FsError!int:
    return int.parse(s)!

--cytest: error
--CompileError: `!` would return `error.InvalidCharacter` and `error.Overflow` from a function that returns `FsError!int`, and the error set `FsError` does not have them. Add them to `FsError`, or handle the error here with `!else` or `try`.
--
--@MainPath():9:12:
--    return int.parse(s)!
--           ^~~~~~~~~~~~~
--
