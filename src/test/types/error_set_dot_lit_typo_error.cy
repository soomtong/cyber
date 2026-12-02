type FsError error:
    case NotFound
    case PermissionDenied

fn describe(err FsError) -> str:
    switch err:
        case .NotFoud:
            return 'missing'
        else:
            return 'other'

--cytest: error
--CompileError: `.NotFoud` is not in the error set `FsError`. Did you mean `.NotFound`? Its names are `NotFound` and `PermissionDenied`.
--
--@MainPath():7:14:
--        case .NotFoud:
--             ^~~~~~~~
--
