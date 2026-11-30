type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

type R = FsError || ParseError!int

--cytest: error
--ParseError: `A || B!T` is ambiguous. Put the union of error sets in parentheses: `(A || B)!T`.
--
--@MainPath():8:18:
--type R = FsError || ParseError!int
--                 ^
--
