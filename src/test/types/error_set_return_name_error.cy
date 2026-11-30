type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn read(path str) -> FsError!str:
    return error.NotFoud

--cytest: error
--CompileError: `error.NotFoud` is not in the error set `FsError` of `FsError!str`. Did you mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():9:12:
--    return error.NotFoud
--           ^~~~~~~~~~~~~
--
