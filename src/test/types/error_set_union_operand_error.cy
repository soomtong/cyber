type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

type Both = FsError || int

--cytest: error
--CompileError: `||` of types combines error sets, and `int` is not an error set. Declare one with `type E error:`.
--
--@MainPath():8:24:
--type Both = FsError || int
--                       ^~~
--@MainPath():8:1:
--type Both = FsError || int
--^~~~~~~~~~~~~~~~~~~~~~~~~~
--
