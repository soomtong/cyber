use os
use meta
use test

-- The OS calls of `os` return the closed set `os.Error`.
test.eq(type.name(os.Error), 'os.Error')
test.eq(type.name(type.of(os.remove_file('src/test/assets/missing.txt'))), 'os.Error!void')

-- A `switch` that names every name of `os.Error` needs no `else`.
fn describe(err os.Error) -> str:
    switch err:
        case error.NotFound, error.NotADirectory, error.IsADirectory:
            return 'path'
        case error.PermissionDenied, error.ReadOnly:
            return 'denied'
        case error.AlreadyExists, error.DirectoryNotEmpty, error.NameTooLong, error.CrossesDevices:
            return 'name'
        case error.NoSpace, error.TooManyOpenFiles, error.OutOfMemory, error.Busy:
            return 'resource'
        case error.Interrupted, error.WouldBlock, error.TimedOut:
            return 'again'
        case error.BrokenPipe, error.ConnectionRefused, error.ConnectionReset, error.AddressInUse, error.Unreachable,
            error.HostNotFound:
            return 'pipe'
        case error.InvalidArgument, error.Unsupported, error.Unknown:
            return 'other'

test.eq(describe(os.from_errno(9999)), 'other')
if meta.system() != .windows:
    test.eq(describe(os.from_errno(2)), 'path')
    test.eq(describe(os.from_errno(13)), 'denied')
    test.eq(describe(os.from_errno(17)), 'name')

-- The small sets of a command combine into a closed set as well.
type StatusError = os.ExitError || os.OutputError

fn status(err StatusError) -> str:
    switch err:
        case error.ExitStatus:
            return 'exit'
        case os.OutputError.TooBig:
            return 'big'

test.eq(status(os.ExitError.ExitStatus), 'exit')
test.eq(status(error.TooBig), 'big')

-- A function that returns `os.Error!T` passes on the errors of `os` with `!`, and can return the value of
-- `os.last_error`, `os.from_errno` and the capture of `!else` as it is.
fn read_or_empty(path str) -> os.Error!str:
    bytes := os.read_file_bytes(path) !else |err|:
        if err == error.NotFound:
            return ''
        return err
    return str(bytes)

fn size_of(path str) -> os.Error!int:
    return read_or_empty(path)!.len()

fn fail_with(code int) -> os.Error!int:
    return os.from_errno(code)

test.eq(size_of('src/test/assets/missing.txt')!, 0)
test.assert(size_of('src/test/modules/os_error_set.cy')! > 0)

fn size_or_kind(path str) -> str:
    n := size_of(path) !else |err|:
        return describe(err)
    return '%{n}'

if meta.system() != .windows:
    test.eq(size_or_kind('src/test/modules'), 'path')
    test.eq(fail_with(13).unwrap_error(), error.PermissionDenied)

-- The errors of a command: `os.RunError` is `os.CmdError` and `ExitStatus`.
fn run_quiet(args []str) -> os.RunError!str:
    return os.cmd(args).read()!.trim()

if meta.system() != .windows:
    test.eq(run_quiet({'echo', 'hi'})!, 'hi')
    test.eq(run_quiet({'false'}).unwrap_error(), error.ExitStatus)
    test.eq(run_quiet({'no-such-program-xyz'}).unwrap_error(), error.NotFound)

--cytest: pass
