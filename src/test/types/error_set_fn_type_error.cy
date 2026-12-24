type FsError error:
    case NotFound
    case PermissionDenied

fn read(path str) -> !str:
    return path

-- An open `!T` does not stand for a closed set.
var f fn(str) -> FsError!str = read

--cytest: error
--CompileError: Expected type `fn(str) -> FsError!str`, found `fn(str) -> !str`.
--
--@MainPath():9:32:
--var f fn(str) -> FsError!str = read
--                               ^~~~
--