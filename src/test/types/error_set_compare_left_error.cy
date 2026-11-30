type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn f(e FsError) -> bool:
    return error.Syntax != e

--cytest: error
--CompileError: `error.Syntax` is not in the error set `FsError`, so the comparison is always false. Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():9:12:
--    return error.Syntax != e
--           ^~~~~~~~~~~~
--
