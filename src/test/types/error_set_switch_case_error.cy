type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn f(e FsError) -> int:
    switch e:
        case error.Syntax:
            return 1
        else:
            return 2

--cytest: error
--CompileError: `error.Syntax` is not in the error set `FsError`. Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():10:14:
--        case error.Syntax:
--             ^~~~~~~~~~~~
--
