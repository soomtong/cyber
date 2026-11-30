type FsError error:
    case NotFound
    case NotFound

--cytest: error
--CompileError: The error set `FsError` lists `NotFound` twice.
--
--@MainPath():3:10:
--    case NotFound
--         ^~~~~~~~
--
