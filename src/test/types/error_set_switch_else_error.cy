type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn f(e FsError) -> int:
    switch e:
        case error.NotFound:
            return 1
        case FsError.PermissionDenied:
            return 2
        else:
            return 3

--cytest: error
--CompileError: The `switch` already handles all cases. Remove the `else`.
--
--@MainPath():14:9:
--        else:
--        ^~~~~
--
