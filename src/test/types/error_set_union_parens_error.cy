type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn load() -> FsError || ParseError!int:
    return 1

--cytest: error
--ParseError: A union of error sets in a type is written in parentheses, `(A || B)` or `(A || B)!T`, or named with `type E = A || B`.
--
--@MainPath():8:22:
--fn load() -> FsError || ParseError!int:
--                     ^
--
