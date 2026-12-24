type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn name(e ParseError):
    var f FsError = e

--cytest: error
--CompileError: Expected `FsError`, found `ParseError`. The error set `FsError` does not have `error.Syntax`. Add it to `FsError`, or handle the error before with `!else`, `try` or `switch`.
--
--@MainPath():9:21:
--    var f FsError = e
--                    ^
--
