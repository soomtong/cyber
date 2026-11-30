type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

e := FsError.Nope

--cytest: error
--CompileError: `error.Nope` is not in the error set `FsError`. Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():8:14:
--e := FsError.Nope
--             ^~~~
--
