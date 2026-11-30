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

fn (&Disk) fetch(path str) -> !str:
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
