type FsError error:
    case NotFound
    case PermissionDenied

fn size(path str) -> FsError!int:
    if path.len() == 0:
        return .NotFund
    return path.len()

--cytest: error
--CompileError: `.NotFund` is not in the error set `FsError` of `FsError!int`. Did you mean `.NotFound`? Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():7:16:
--        return .NotFund
--               ^~~~~~~~
--
