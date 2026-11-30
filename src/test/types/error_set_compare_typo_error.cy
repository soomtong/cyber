type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn read(path str) -> FsError!str:
    return error.NotFound

_ = read('/nonexistent') !else |err|:
    if err == error.NotFoud:
        print('typo branch')
    panic('x')

--cytest: error
--CompileError: `error.NotFoud` is not in the error set `FsError`, so the comparison is always false. Did you mean `error.NotFound`? Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():12:15:
--    if err == error.NotFoud:
--              ^~~~~~~~~~~~~
--
