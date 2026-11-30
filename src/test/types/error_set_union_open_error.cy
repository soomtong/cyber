type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

type Both = FsError || error

--cytest: error
--CompileError: `||` combines error sets, and `error` is the open set of every name. Use `!T` for a result with any error.
--
--@MainPath():8:24:
--type Both = FsError || error
--                       ^~~~~
--@MainPath():8:1:
--type Both = FsError || error
--^~~~~~~~~~~~~~~~~~~~~~~~~~~~
--
