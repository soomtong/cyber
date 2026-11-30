type FsError error:
    case NotFound str

--cytest: error
--ParseError: An error set case has no payload. Return a struct or a choice, or fill a `Diag`, for the details of a failure.
--
--@MainPath():2:22:
--    case NotFound str
--                     ^
--
