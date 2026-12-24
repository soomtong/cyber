type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn name(err error):
    var e FsError = err

--cytest: error
--CompileError: Expected `FsError`, found `error`. An open `error` can hold any name and `FsError` has only some. Pick a name of `FsError` with `switch` on the error, or use an open `!T`.
--
--@MainPath():9:21:
--    var e FsError = err
--                    ^~~
--
