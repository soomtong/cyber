type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

fn f(e FsError) -> int:
    switch e:
        case error.NotFound:
            return 1

--cytest: error
--CompileError: The `switch` on the error set `FsError` does not handle `error.PermissionDenied`. Add a `case` for each, or an `else`.
--
--@MainPath():9:5:
--    switch e:
--    ^~~~~~~~~
--
