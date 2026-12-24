type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn wrap(r !int) -> FsError!int:
    return r

--cytest: error
--CompileError: Expected `FsError!int`, found `!int`. An open `error` can hold any name and `FsError` has only some. Pick a name of `FsError` with `switch` on the error, or use an open `!T`.
--
--@MainPath():9:12:
--    return r
--           ^
--
