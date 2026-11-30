type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn f() -> int!int:
    return 1

--cytest: error
--CompileError: The type before `!` in `E!T` must be an error set, and `int` is not one. Declare one with `type E error:`, or write `!T` for a result with any error.
--
--@MainPath():8:11:
--fn f() -> int!int:
--          ^~~
--
