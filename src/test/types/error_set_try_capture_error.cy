type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn read(path str) -> FsError!str:
    return path

fn f() -> int:
    try:
        _ = read('a')!
        return 0
    else |err|:
        if err == error.Syntax:
            return 1
        return 2

--cytest: error
--CompileError: `error.Syntax` is not in the error set `FsError`, so the comparison is always false. Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():16:19:
--        if err == error.Syntax:
--                  ^~~~~~~~~~~~
--
