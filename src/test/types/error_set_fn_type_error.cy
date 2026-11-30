type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn read(path str) -> FsError!str:
    return path

var f fn(str) -> !str = read

--cytest: error
--CompileError: Expected type `fn(str) -> !str`, got `fn(str) -> FsError!str`.
--
--@MainPath():11:25:
--var f fn(str) -> !str = read
--                        ^~~~
--
