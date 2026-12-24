type FsError error:
    case NotFound

fn check(n int) -> FsError!void:
    if n == 0:
        return error.NotFound

check(1)!
check(0)!

--cytest: panic
--panic: Unwrapped the error `error.NotFound`.
--
--[trace]
--@MainPath():9:1 main:
--check(0)!
--^
