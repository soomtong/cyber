type FsError error:
    case NotFound
    case PermissionDenied

type ParseError error:
    case Syntax

type Source trait:
    fn fetch(path str) -> FsError!str

type Disk:
    with Source
    n int

-- A larger set than the trait's does not implement it.
fn (&Disk) fetch(path str) -> (FsError || ParseError)!str:
    return path

--cytest: error
--CompileError: `Disk` does not implement `fn fetch(Source, str) -> FsError!str` from `Source`.
--
--@MainPath():12:10:
--    with Source
--         ^~~~~~
--@MainPath():11:1:
--type Disk:
--^~~~~~~~~~
--