use io
use meta
use c

#[cond=meta.system() == .macos]
use macos 'os.macos.cy'

#[cond=meta.system() == .linux]
use linux 'os.linux.cy'

#[cond=meta.system() != .windows]
use lc 'libc'

#[cond=meta.system() == .windows]
use windows 'os.windows.cy'

#[cond=meta.system() == .windows]
use kernel32 'windows/kernel32.cy'

#[cond=meta.system() == .windows]
use win32 'windows/windows.cy'

--| Contains system level functions.
--|
--| ## Architecture:
--| This module provides a cross-platform API for OS operations.
--| Platform-specific implementations are in separate modules:
--| - os.macos.cy: macOS-specific implementations
--| - os.windows.cy: Windows-specific implementations
--| - os.linux.cy: Linux-specific implementations
--|
--| Sample usage:
--| ```cy
--| use os
--| 
--| if os.get_env('HOME') |home|:
--|     print(home)
--| ```

type c_int = c.c_int

--| Platform-specific file descriptor type
type FileHandle = switch meta.system():
    case .windows => Ptr[void]
    else => lc.fd_t

--| The errors of an OS call. The names are the same on every platform.
--| `from_errno` and `from_win32_error` convert an OS error code to a name, and `last_os_error()` returns the code of
--| the last failed call. The table of codes is in the manual ('OS errors').
type Error error:
    case NotFound
    case PermissionDenied
    case AlreadyExists
    case NotADirectory
    case IsADirectory
    case DirectoryNotEmpty
    case NoSpace
    case ReadOnly
    case NameTooLong
    case TooManyOpenFiles
    case Busy
    case CrossesDevices
    case Interrupted
    case WouldBlock
    case TimedOut
    case BrokenPipe
    case ConnectionRefused
    case ConnectionReset
    case AddressInUse
    case Unreachable
    case HostNotFound
    case OutOfMemory
    case InvalidArgument
    case Unsupported
    case Unknown

--| The error of a command whose output is over the limit of 10 MiB. The limit applies to the stdout and to the stderr
--| that `Cmd.read` and `Cmd.run_status` capture, and to a line or the rest of the output that a `Process` reads.
type OutputError error:
    case TooBig

--| The error of a command with a stage that ended with an exit code other than 0 or was stopped by a signal.
type ExitError error:
    case ExitStatus

--| The errors of the methods that do not check the exit code: `Cmd.run_status`, `Cmd.start`, `Cmd.detach` and the
--| reads of a `Process`. They are the OS errors and `TooBig`.
--| `TimedOut` means that the time limit of `Cmd.timeout` passed. `Interrupted` means that the host asked the VM to
--| stop, but the thread keeps running.
type CmdError = Error || OutputError

--| The errors of the methods that check the exit code: `Cmd.run`, `Cmd.read` and `Process.wait`. They are the errors
--| of `CmdError` and `ExitStatus`.
type RunError = CmdError || ExitError

--| Default SIMD vector bit size.
#[bind] global vecBitSize int

--| Returns the standard error handle. Closing it is a no-op.
fn stderr() -> File:
    return std_file(2)

--| Returns the standard input handle. Its reads go through the same buffer as `read_line`, `input` and
--| `read_stdin`, so they can be mixed. Closing it is a no-op.
fn stdin() -> File:
    return std_file(0)

--| Returns the standard output handle. Closing it is a no-op.
fn stdout() -> File:
    return std_file(1)

-fn std_file(n int) -> File:
    #if meta.system() == .windows:
        var id win32.DWORD = win32.STD_INPUT_HANDLE
        if n == 1:
            id = win32.STD_OUTPUT_HANDLE
        else n == 2:
            id = win32.STD_ERROR_HANDLE
        return {fd: kernel32.GetStdHandle(id), std: n + 1}
    #else:
        return {fd: lc.fd_t(n), std: n + 1}

--| Reads the next line of stdin and returns it without its line break (`\n` or `\r\n`). The last line may have none.
--| Returns `none` at the end of the input. The input ends when a pipe or a file runs out, or after Ctrl-D (Ctrl-Z and
--| Enter on Windows) at a terminal.
--| On Linux and macOS the host can stop the VM while the call waits (`cl_vm_interrupt`).
#[runs_script]
fn read_line() -> Error!?str:
    raw := stdin_op(0, 0)
    if raw.fail != 0:
        return os_error(raw.fail)
    if raw.code == 0:
        return none
    return raw.out

--| Prints `prompt` without a line break and reads a line of stdin, as `read_line` does. The prompt is printed only
--| when stdin is a terminal, like `read -p` of a shell. Input from a pipe or a file gets no prompt, so the output
--| stays clean for the next program.
--| ```cy
--| name := os.input('Name: ')! ?else 'stranger'
--| ```
#[runs_script]
fn input(prompt str) -> Error!?str:
    if stdin().is_terminal():
        prints(prompt)
    return read_line()

--| Prints `prompt` and reads a line of stdin without showing what is typed, for a password. When stdin is not a
--| terminal (a pipe), the line is read as `input` reads it, without the prompt.
#[runs_script]
fn read_password(prompt str) -> Error!?str:
    if stdin().is_terminal():
        prints(prompt)
    raw := stdin_op(2, 0)
    if raw.fail != 0:
        return os_error(raw.fail)
    if raw.code == 0:
        return none
    return raw.out

--| Returns the rest of stdin, until its end.
#[runs_script]
fn read_stdin() -> Error!str:
    raw := stdin_op(1, 0)
    if raw.fail != 0:
        return os_error(raw.fail)
    return raw.out

--| Returns the lines of stdin, for `for`. An error ends the loop and runs its `else |err|:` block:
--| ```cy
--| for os.stdin_lines() |line|:
--|     print(line.upper())
--| else |err|:
--|     eprint(err)
--| ```
fn stdin_lines() -> StdinLines:
    return {}

--| The lines of stdin, for `for`. See `stdin_lines`.
type StdinLines:
    -unused int = 0

fn (&StdinLines) iterator() -> int:
    return 0

#[runs_script]
fn (&StdinLines) next(count &int) -> Error!?str:
    line := read_line()!
    if line == none:
        return none
    count.* += 1
    return line

-- `op` is a `StdinOp` of `os.zig`. Like `cmd_run`, it calls again when the host function returns
-- `CmdFail.interrupted` (11), so that the checkpoint of the loop stops the VM.
-- In a fiber on POSIX only the fiber waits for input. The host function does not wait (`op` + 16) and returns
-- `CmdFail.would_block` (13), and the fiber waits until stdin can be read. Nothing is taken from stdin during that
-- wait, so a fiber that is cancelled then loses no input.
-- A password is the exception. Its read blocks the whole thread, because the terminal does not echo during it.
#[runs_script]
-fn stdin_op(op int, n int) -> CmdRaw:
    flag := 0
    #if meta.system() == .macos or meta.system() == .linux:
        if op != 2 and @in_fiber():
            flag = 16
    while:
        raw := _stdin_op(op + flag, n)
        if raw.fail == 13:
            @await_fd(0, 1)
            continue
        -- Another thread reads stdin. The fiber looks again later, so that its thread does not wait for the lock.
        if raw.fail == 14:
            @fiber_sleep(10_000_000)
            continue
        if raw.fail != 11:
            return raw

#[bind] -fn _stdin_op(op int, n int) -> CmdRaw

#[bind] -fn _is_terminal(handle int) -> bool
#[bind] -fn _restore_terminal()

-- For `term.raw`, in `os` because they read its stdin buffer (`os_keys.zig`).
#[bind] fn _raw_on(signals bool) -> int
#[bind] fn _raw_off(id int)
#[bind] fn _raw_read(wait_ms int, nowait bool, status [&]int) -> str

const AccessExists  = c_int(0)  -- F_OK
const AccessRead    = c_int(4)  -- R_OK
const AccessWrite   = c_int(2)  -- W_OK
const AccessExecute = c_int(1)  -- X_OK
type AccessMode = c_int

const ns_per_us = 1000
const ns_per_ms = 1000 * ns_per_us
const ns_per_s = 1000 * ns_per_ms

--| Attempts to access a file at the given `path` with `mode`. On Windows it only checks that the path exists.
fn access_file(path str, mode AccessMode) -> Error!void:
    #if meta.system() == .windows:
        return windows.access_file(path)
    #else:
        cpath := str.initz(path)
        code := lc.access(cpath.ptr, mode)
        if code != 0:
            return last_error()

--| Returns the command line arguments.
fn args() -> []str:
    return _args(type.id(RawBuffer[byte]))

#[bind] fn _args(buffer_t int) -> []str
#[bind] -fn _hostname() -> str

--| Returns the path of a locally cached file of `url`.
--| If no such file exists locally, it's fetched from `url`. It panics if the download fails or if the local copy is
--| damaged. `cyber -r` downloads the file again.
#[bind] fn cache_url(url str) -> str

--| Copies the contents of the file at `src_path` to `dst_path`, which is created or replaced. The permissions and the
--| times of the file are not copied.
--| Returns `error.IsADirectory` when `src_path` is a directory, and `error.InvalidArgument` when both paths name the
--| same file. `dst_path` is not changed in either case.
fn copy_file(src_path str, dst_path str) -> Error!void:
    #if meta.system() == .windows:
        -- Two paths to one file: `CopyFileW` would answer that it is in use.
        src_info := file_info(src_path)!
        if src_info.kind == .directory:
            return error.IsADirectory
        dst_info := file_info(dst_path) !else none
        if dst_info |d|:
            if d.inode != 0 and d.inode == src_info.inode and d.device == src_info.device:
                return error.InvalidArgument
        src16 := windows.pathToUtf16Le(src_path)!
        dst16 := windows.pathToUtf16Le(dst_path)!
        if kernel32.CopyFileW(src16.ptr, dst16.ptr, windows.FALSE) == windows.FALSE:
            return windows.fromWin32Error()

    #else:
        src := open_file(src_path)!
        src_info := src.info()!
        if src_info.kind == .directory:
            return error.IsADirectory
        -- Opened without truncating, so that a path to the same file (or a link to it) does not empty it.
        dst := create_file(dst_path, false)!
        dst_info := dst.info()!
        if dst_info.inode == src_info.inode and dst_info.device == src_info.device:
            return error.InvalidArgument
        if lc.ftruncate(dst.fd, lc.off_t(0)) != 0:
            return last_error()
        #if meta.system() == .macos:
            if lc.macos.fcopyfile(src.fd, dst.fd, none, lc.macos.COPYFILE_DATA) != 0:
                return last_error()
        #else:
            buf := []byte(64 * 1024, 0)
            while:
                n := src.read_plain(buf.span()) !else |err|:
                    if err == error.Interrupted:
                        continue
                    return err
                if n == 0:
                    break
                dst.write_all(buf[0..n])!

--| Creates the directory at `path`.
fn create_dir(path str) -> Error!void:
    #if meta.system() == .windows:
        path16 := windows.pathToUtf16Le(path)!
        if kernel32.CreateDirectoryW(path16.ptr, none) == windows.FALSE:
            return windows.fromWin32Error()
    #else:
        cpath := str.initz(path)
        if lc.mkdir(cpath.ptr, lc.DefaultDirMode) != 0:
            return last_error()

--| Creates the directory at `path` and the missing directories above it. A directory that is already at `path` is not
--| an error. A file at `path` is `error.AlreadyExists`.
fn create_dir_all(path str) -> Error!void:
    try:
        create_dir(path)!
        return
    else |err|:
        if err != error.NotFound:
            -- Windows can answer `PermissionDenied` for a drive root that is there.
            if is_dir(path):
                return
            return err
        parent := parent_dir(path) ?else return err
        create_dir_all(parent)!
    -- Another process can create the directory in between.
    create_dir(path) !else |err|:
        if err != error.AlreadyExists or !is_dir(path):
            return err

-- Whether `path` is a directory or a link to one.
-fn is_dir(path str) -> bool:
    info := file_info(path) !else return false
    return info.kind == .directory

-- The path without its last part, or `none` when there is no part above it (`a`, `/a`, `C:\a`).
-fn parent_dir(path str) -> ?str:
    end := path.len()
    while end > 0 and is_sep(path[end - 1]):
        end -= 1
    while end > 0 and !is_sep(path[end - 1]):
        end -= 1
    while end > 0 and is_sep(path[end - 1]):
        end -= 1
    if end == 0:
        return none
    parent := path[..end]
    #if meta.system() == .windows:
        -- A drive (`C:`) exists or does not. It cannot be created.
        if parent.len() == 2 and parent[1] == ':':
            return none
    return parent

-fn is_sep(b byte) -> bool:
    #if meta.system() == .windows:
        return b == '/' or b == '\\'
    #else:
        return b == '/'

fn create_file(path str) -> Error!File:
    return create_file(path, true)

--| Creates and opens the file at `path`. If `truncate` is true, an existing file will be truncated.
fn create_file(path str, truncate bool) -> Error!File:
    #if meta.system() == .windows:
        file := windows.create_file(path, truncate)!
        file.guard = _fd_guard(as[int] file.fd)
        return file
    #else:
        flags := lc.O_WRONLY || lc.O_CREAT || lc.O_CLOEXEC
        if truncate:
            flags ||= lc.O_TRUNC
        cpath := str.initz(path)
        fd := lc.open(cpath.ptr, flags, lc.DefaultFileMode)
        if fd == -1:
            return last_error()
        return {fd: fd, guard: _fd_guard(as[int] fd)}

--| Returns the directory for temporary files, without a trailing separator. It is `TMPDIR`, or `/tmp` when `TMPDIR`
--| is not set. On Windows it is the first of `TMP`, `TEMP` and `USERPROFILE` that is set, or else the Windows
--| directory. The function does not check that the directory exists.
fn temp_dir() -> str:
    #if meta.system() == .windows:
        for {'TMP', 'TEMP', 'USERPROFILE'} |name|:
            if get_env(name) |dir|:
                if dir.len() > 0:
                    return trim_seps(dir)
        root := get_env('SystemRoot') ?else ''
        return if (root.len() == 0) 'C:\\Windows' else trim_seps(root)
    #else:
        dir := get_env('TMPDIR') ?else '/tmp'
        if dir.len() == 0:
            return '/tmp'
        return trim_seps(dir)

--| Returns the directory for the user's cached data, or `none` when the variables that name it are not set. A program
--| may keep data there between runs, and the user may delete it. A program keeps its files there in a directory of
--| its own. The function does not check that the directory exists.
--| The directory depends on the system, as with Go's `os.UserCacheDir`:
--| - Linux and other Unix: `XDG_CACHE_HOME`, or `~/.cache`. Each is used only as an absolute path, as the XDG
--|   specification says.
--| - macOS: `~/Library/Caches`
--| - Windows: `LocalAppData`
fn cache_dir() -> ?str:
    #if meta.system() == .windows:
        dir := get_env('LocalAppData') ?else return none
        return if (dir.len() == 0) none else trim_seps(dir)
    #else meta.system() == .macos:
        home := get_env('HOME') ?else return none
        return if (!home.starts_with('/')) none else home_join(home, 'Library/Caches')
    #else:
        if get_env('XDG_CACHE_HOME') |dir|:
            if dir.starts_with('/'):
                return trim_seps(dir)
        home := get_env('HOME') ?else return none
        return if (!home.starts_with('/')) none else home_join(home, '.cache')

-- `home/sub` with one separator between, even when `home` is `/`.
-fn home_join(home str, sub str) -> str:
    base := trim_seps(home)
    return if (base.ends_with('/')) base + sub else base + '/' + sub

--| Creates a new directory in `temp_dir()` and returns its path. The name starts with `prefix` and ends with random
--| characters. Outside Windows only the user can read the directory (mode 0700, as `mkdtemp`). On Windows it has the
--| permissions of `temp_dir()`.
--| The caller removes the directory with `remove_dir_all`. A `prefix` with a separator or a NUL is
--| `error.InvalidArgument`.
fn make_temp_dir(prefix str) -> Error!str:
    for 0..prefix.len() |i|:
        -- A NUL would end the C string before `XXXXXX`.
        if is_sep(prefix[i]) or prefix[i] == 0:
            return error.InvalidArgument
    base := temp_dir() + path_sep + prefix
    #if meta.system() == .windows:
        seed := nano_time()!
        for 0..100 |i|:
            -- The name need not be secret, only new. `CreateDirectoryW` fails when the directory exists.
            n := (seed + i * 7919) && 0xffffffffff
            dir := base + n.fmt(.hex)
            create_dir(dir) !else |err|:
                if err == error.AlreadyExists:
                    continue
                return err
            return dir
        return error.AlreadyExists
    #else:
        template := str.initz(base + 'XXXXXX')
        res := lc.mkdtemp(template.ptr)
        if res == none:
            return last_error()
        return c.from_strz(res)

--| Returns the current working directory.
fn cwd() -> Error!str:
    #if meta.system() == .windows:
        return windows.cwd()
    #else:
        buf := [lc.PATH_MAX]byte(0)
        if lc.getcwd(*buf[0], as buf.len()) == none:
            return last_error()
        return c.from_strz(*buf[0])

--| Changes the current working directory.
fn chdir(path str) -> Error!void:
    #if meta.system() == .windows:
        return windows.set_cwd(path)
    #else:
        cpath := str.initz(path)
        if lc.chdir(cpath.ptr) == -1:
            return last_error()

--| Runs the program `args[0]` with the rest of `args` as its arguments and returns its stdout, stderr and exit code.
--| There is no shell: an argument is passed as it is. stdin is empty. For a program that a signal stopped, `code` is
--| 128 plus the signal number.
--| A program that cannot be started is a panic (`error.NotFound` and the like). `exec` is `os.cmd(args).run_status()`
--| with a panic for an error. Use `cmd` to get the errors as values, and for pipes, a working directory, environment
--| variables, input and a time limit.
#[runs_script]
fn exec(args AsSpan[str]) -> ExecResult:
    raw := cmd(args).launch(2)
    if raw.fail != 0:
        panic('%{cmd_error(raw.fail)}')
    return {out: raw.out, err: raw.err, code: raw.code}

--| The outcome of a program or a pipeline: what it wrote to stdout and stderr, and its exit code.
--| From `Cmd.run_status`, `code` is 0 when every stage succeeded. On Windows it is the whole exit code, unsigned
--| (`exit 256` is 256).
type ExecResult:
    out  str
    err  str
    code int

--| A command: a program with its arguments, or several programs that are joined by pipes, and where and how they run.
--| Each program is a stage of the command.
--| A `Cmd` is a value. Nothing starts until a method such as `run`, `read`, `run_status`, `start` or `detach` is
--| called, and a command can be run again.
--| There is no shell. An argument reaches the program as it is, with its spaces, quotes and `$`, so text from outside
--| cannot turn into more arguments or another command. A pipe, a working directory, an environment variable, a file
--| for a stream and a time limit are set with methods instead of shell syntax.
--| Sample usage:
--| ```cy
--| use os
--|
--| branch := os.cmd({'git', 'rev-parse', '--abbrev-ref', 'HEAD'}).read()!.trim()
--| top := os.cmd({'du', '-sk', dir}).pipe(os.cmd({'sort', '-rn'})).read()!
--| os.cmd({'make', 'test'}).dir('build').env('CI', '1').stdout_file('build.log').run()!
--| res := os.cmd({'grep', '-c', 'TODO'}).stdin(text).timeout(time.seconds(5)).run_status()!
--| if res.code != 0:
--|     eprint(res.err)
--| ```
type Cmd:
    -stages []CmdStage
    -- The stdin of the first stage: a `CmdIo` and the text or the path.
    -in_io  int = 0
    -in     str = ''
    -- The stdout of the last stage: a `CmdIo` and the path.
    -out_io int = 0
    -out    str = ''
    -- 0 for no time limit, -1 for a limit that is not over 0.
    -limit_ms int = 0

-type CmdStage:
    args []str
    -- Empty for the working directory of this process.
    dir  str
    -- Names and values in turn.
    env  []str
    -- The stderr of the stage: a `CmdIo` and the path.
    err_io int = 0
    err    str = ''

-- Mirrored by `CmdIo` in `os.zig`:
-- - 0: what the method that runs the command says
-- - 1: the input text
-- - 2: a file that is read, or created or emptied
-- - 3: a file that is created or added to
-- - 4: (stderr) the stdout
-const CmdIoText = 1
-const CmdIoFile = 2
-const CmdIoAppend = 3
-- stderr only: where the stdout of the stage goes.
-const CmdIoStdout = 4

--| Returns the path of the program `name` that `os.cmd` would run, or `none` when there is none. Like `which` in the
--| shell, Bun's `Bun.which` and Python's `shutil.which`.
--| A name without a path separator is looked up in the directories of `PATH` as it is now (`os.set_env` counts), in
--| order. Empty entries are skipped, and the current directory is looked in only when `PATH` names it (`.`), on
--| Windows too. A candidate is a file (after links) that may be executed; on Windows a file with an extension of
--| `PATHEXT` that `os.cmd` can run (`.com`, `.exe`, `.bat`, `.cmd`), tried in the order of `PATHEXT` and
--| added in lower case, as Go does: `which('cmd')` and `which('cmd.exe')` give the same path.
--| A name with a separator is a path, returned as it is when it names such a file.
fn which(name str) -> ?str:
    path := _which(name)
    if path.len() == 0:
        return none
    return path

#[bind] -fn _which(name str) -> str

--| Returns a command that runs the program `args[0]` with the rest of `args` as its arguments.
--| A program name without a `/` is looked up in `PATH` as it is now, as `os.which` does. A program that is not found
--| is `error.NotFound` before any stage starts, and one that may not be executed is `error.PermissionDenied`.
fn cmd(args AsSpan[str]) -> Cmd:
    var list []str = {}
    list += args.span()
    return {stages: {CmdStage{args: list, dir: '', env: {}}}}

-fn (&Cmd) with_stages(stages []CmdStage) -> Cmd:
    return {stages: stages, in_io: self.in_io, in: self.in, out_io: self.out_io, out: self.out, limit_ms: self.limit_ms}

--| Returns this command with its stdout joined to the stdin of `next`. The result runs both at once.
--| It succeeds when both do. A stage that is stopped because the next one closed its input (as `head` does) counts as
--| a success.
--| The stdin of the result is that of this command, and its stdout is that of `next`. Text or a file that `stdin` or
--| `stdin_file` gave to `next` is not used, since the stdin of `next` is the pipe. A file that `stdout_file` gave to
--| this command is not used either. The time limit is the shorter one of the two.
fn (&Cmd) pipe(next Cmd) -> Cmd:
    limit := self.limit_ms
    if next.limit_ms != 0 and (limit == 0 or next.limit_ms < limit):
        limit = next.limit_ms
    return {stages: self.stages + next.stages, in_io: self.in_io, in: self.in, out_io: next.out_io, out: next.out,
        limit_ms: limit}

--| Returns this command with `path` as the working directory of every stage it has so far.
fn (&Cmd) dir(path str) -> Cmd:
    var stages []CmdStage = {}
    for self.stages |stage|:
        stages += CmdStage{args: stage.args, dir: path, env: stage.env, err_io: stage.err_io, err: stage.err}
    return self.with_stages(stages)

--| Returns this command with the environment variable `name` set to `value` for every stage it has so far.
--| The other variables are those of this process when the command runs. A `PATH` set here reaches the program, but the
--| program itself is looked up in the `PATH` of this process.
fn (&Cmd) env(name str, value str) -> Cmd:
    var stages []CmdStage = {}
    for self.stages |stage|:
        stages += CmdStage{args: stage.args, dir: stage.dir, env: stage.env + name + value, err_io: stage.err_io,
            err: stage.err}
    return self.with_stages(stages)

--| Returns this command with `text` as the stdin of its first stage, in place of a file that `stdin_file` gave.
fn (&Cmd) stdin(text str) -> Cmd:
    return {stages: self.stages, in_io: CmdIoText, in: text, out_io: self.out_io, out: self.out, limit_ms: self.limit_ms}

--| Returns this command with the file at `path` as the stdin of its first stage, in place of text that `stdin`
--| gave. The file is opened when the command runs. A relative path is relative to the working directory of this
--| process, not to that of `dir`.
fn (&Cmd) stdin_file(path str) -> Cmd:
    return {stages: self.stages, in_io: CmdIoFile, in: path, out_io: self.out_io, out: self.out, limit_ms: self.limit_ms}

--| Returns this command with the stdout of its last stage written to the file at `path`. When the command runs, the
--| file is created, or emptied if it exists. A relative path is relative to the working directory of this process.
--| `read` cannot be used with it, and `run_status` returns an empty `out`.
fn (&Cmd) stdout_file(path str) -> Cmd:
    return {stages: self.stages, in_io: self.in_io, in: self.in, out_io: CmdIoFile, out: path, limit_ms: self.limit_ms}

--| Like `stdout_file`, but the output is added to the end of the file.
fn (&Cmd) stdout_append(path str) -> Cmd:
    return {stages: self.stages, in_io: self.in_io, in: self.in, out_io: CmdIoAppend, out: path, limit_ms: self.limit_ms}

--| Returns this command with the stderr of every stage it has so far written to the file at `path`. When the command
--| runs, the file is created, or emptied if it exists. Stages that name the same file write to it together. What goes
--| to the file is not in the `err` of `run_status`.
fn (&Cmd) stderr_file(path str) -> Cmd:
    return self.stderr_to(CmdIoFile, path)

--| Like `stderr_file`, but the output is added to the end of the file.
fn (&Cmd) stderr_append(path str) -> Cmd:
    return self.stderr_to(CmdIoAppend, path)

--| Returns this command with the stderr of every stage it has so far going where the stdout of that stage goes, like
--| `2>&1`. That is the pipe to the next stage, what `read` or `start` reads, the file of `stdout_file`, or the stdout
--| of this process.
--| The two streams are written in the order the program writes them. On Windows this process joins them, so what is
--| written at nearly the same time can change places there, even inside a line. `run_status` does not return this
--| stderr in `err`.
fn (&Cmd) stderr_to_stdout() -> Cmd:
    return self.stderr_to(CmdIoStdout, '')

-fn (&Cmd) stderr_to(io int, path str) -> Cmd:
    var stages []CmdStage = {}
    for self.stages |stage|:
        stages += CmdStage{args: stage.args, dir: stage.dir, env: stage.env, err_io: io, err: path}
    return self.with_stages(stages)

--| Returns this command with the time limit `d` (`time.seconds(5)`), rounded up to whole milliseconds. When the limit
--| passes before the command ends, its stages are stopped (`SIGKILL`, `TerminateProcess`) and the method that ran it
--| returns `error.TimedOut`. The programs that a stage started itself are not stopped. A limit of 0 or less is
--| `error.InvalidArgument` when the command runs.
fn (&Cmd) timeout(d Duration) -> Cmd:
    -- -1 is refused when the command runs.
    limit := -1
    if !d.is_negative():
        limit = d.secs() * 1000 + (d.subsec_nanos() + 999_999) / 1_000_000
        if limit == 0:
            limit = -1
    return {stages: self.stages, in_io: self.in_io, in: self.in, out_io: self.out_io, out: self.out, limit_ms: limit}

--| Runs the command and waits for it. Its stdin, stdout and stderr are those of this process, except where `stdin`
--| gave it text or a method such as `stdin_file` or `stdout_file` gave it a file.
--| When the host asks the VM to stop (`cl_vm_interrupt`), the stages are stopped and so is the VM.
--| Returns an error in these cases:
--| - `error.ExitStatus` when a stage ends with an exit code other than 0 or is stopped by a signal
--| - `error.TimedOut` when the time limit passed
--| - `error.NotFound`, `error.PermissionDenied` and the like when a program cannot be started or a file cannot be
--|   opened
#[runs_script]
fn (&Cmd) run() -> RunError!void:
    raw := self.launch(0)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    if raw.code != 0:
        return error.ExitStatus

--| Runs the command, waits for it and returns what its last stage wrote to stdout. stderr is that of this process.
--| Without `stdin` or `stdin_file`, the first stage reads an empty input.
--| Returns the errors of `run`, `error.TooBig` when the output is over 10 MiB, and `error.InvalidArgument` when
--| `stdout_file` or `stdout_append` sent the output to a file.
#[runs_script]
fn (&Cmd) read() -> RunError!str:
    if self.out_io != 0:
        return error.InvalidArgument
    raw := self.launch(1)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    if raw.code != 0:
        return error.ExitStatus
    return raw.out

--| Runs the command, waits for it and returns the stdout of its last stage, the stderr of all stages and the exit
--| code.
--| An exit code other than 0 is not an error here. `code` is that of the last stage that failed. For a stage that a
--| signal stopped it is 128 plus the signal number.
--| Without `stdin` or `stdin_file`, the first stage reads an empty input. A stream that goes to a file is not in the
--| result.
--| Returns an error only in these cases:
--| - `error.NotFound` and the like when a program cannot be started or a file cannot be opened
--| - `error.TimedOut` when the time limit passed
--| - `error.TooBig` when stdout or stderr is over 10 MiB
#[runs_script]
fn (&Cmd) run_status() -> CmdError!ExecResult:
    raw := self.launch(2)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return {out: raw.out, err: raw.err, code: raw.code}

-- Hands the stages to the host as flat spans. `counts` has three numbers per stage: arguments, environment pairs
-- and the `CmdIo` of stderr.
#[runs_script]
-fn (&Cmd) launch(mode int) -> CmdRaw:
    var args []str = {}
    var counts []int = {}
    var dirs []str = {}
    var envs []str = {}
    var errs []str = {}
    for self.stages |stage|:
        args += stage.args
        counts += stage.args.len()
        counts += stage.env.len() / 2
        counts += stage.err_io
        dirs += stage.dir
        envs += stage.env
        errs += stage.err
    texts := []str{self.in, self.out}
    opts := []int{self.in_io, self.out_io, self.limit_ms}
    -- In a fiber only the fiber waits for a command that runs to its end (`run`, `read`, `run_status`). The command
    -- runs on a thread of the worker pool (`docs/decisions/project_io_blocking_model.md` 규칙 4). Cancelling the fiber
    -- during the wait does not stop the command: it runs until it ends or its time limit passes.
    -- The entry fiber of a scope's thread runs the command on its own thread (`@offload_blocking`).
    if mode <= 2 and @offload_blocking():
        return (spawn cmd_run(args, counts, dirs, envs, errs, texts, opts, mode)).await()
    return cmd_run(args, counts, dirs, envs, errs, texts, opts, mode)

-fn cmd_run(args []str, counts []int, dirs []str, envs []str, errs []str, texts []str, opts []int, mode int) -> CmdRaw:
    -- When the host asks the VM to stop, the host function stops the stages and returns `CmdFail.interrupted` (11).
    -- The checkpoint of this loop then stops the VM, so the result is never taken for that of the command.
    -- While a worker thread waits for the command, another task can use its place on the CPU.
    while:
        c.blocking_begin()
        raw := _cmd_run(args.span(), counts.span(), dirs.span(), envs.span(), errs.span(), texts.span(), opts.span(),
            mode)
        c.blocking_end()
        if raw.fail != 11:
            return raw

--| Starts the command and returns it while it runs, to read the stdout of its last stage a line at a time.
--| stderr is that of this process. Without `stdin` or `stdin_file`, the first stage reads an empty input. The time
--| limit of `timeout` counts from this call.
--| Returns the errors of `run` when a program cannot be started or a file cannot be opened, and
--| `error.InvalidArgument` when `stdout_file` or `stdout_append` sent the output to a file.
--| Sample usage:
--| ```cy
--| p := os.cmd({'ping', '-c', '3', 'localhost'}).start()!
--| while p.read_line()! |line|:
--|     print('> ' + line)
--| p.wait()!
--| ```
#[runs_script]
fn (&Cmd) start() -> CmdError!Process:
    if self.out_io != 0:
        return error.InvalidArgument
    raw := self.launch(3)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return {id: raw.code}

--| Starts the command and returns the process id of its last stage without waiting for the command. This is for a
--| program that keeps running on its own, such as a server.
--| stdin is empty without `stdin` or `stdin_file`. stdout and stderr are dropped unless a method sends them to a file
--| (`stdout_file`, `stderr_file`).
--| The command is not stopped when this `Cmd` value, the eval or the VM ends, nor by `cl_vm_interrupt`. On POSIX it is
--| in a process group of its own, so a Ctrl-C at the terminal does not reach it. The host reaps it when it ends.
--| Returns the errors of `run` when a program cannot be started or a file cannot be opened. A time limit is
--| `error.InvalidArgument`, since nothing would stop the command.
--| On Windows, a file that is added to (`stdout_append`, `stderr_append`) or that two streams share
--| (`stdout_file(p).stderr_to_stdout()`) is `error.Unsupported`. This process writes such a file for the programs,
--| and they run on after it ended. Send stdout and stderr to a new file each. For the same reason a pipeline breaks
--| off on Windows when this process ends.
--| Sample usage:
--| ```cy
--| pid := os.cmd({'python3', '-m', 'http.server', '8000'}).stdout_file('out.log').stderr_file('err.log').detach()!
--| ```
#[runs_script]
fn (&Cmd) detach() -> CmdError!int:
    if self.limit_ms != 0:
        return error.InvalidArgument
    #if meta.system() == .windows:
        if self.needs_this_process():
            return error.Unsupported
    raw := self.launch(4)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return raw.code

-- Whether a file is added to, or is shared by two streams. On Windows `CmdRelay` of `os.zig` writes such a file.
-fn (&Cmd) needs_this_process() -> bool:
    if self.out_io == CmdIoAppend:
        return true
    var files []str = {}
    if self.out_io == CmdIoFile:
        files += self.out
        if self.stages.last().err_io == CmdIoStdout:
            return true
    for self.stages |stage|:
        if stage.err_io == CmdIoAppend:
            return true
        if stage.err_io == CmdIoFile:
            if files.contains(stage.err):
                return true
            files += stage.err
    return false

--| A running command, which `Cmd.start` returns. Its stdout is read with `read_line` or `read_all`, and `wait` or
--| `wait_code` waits for its end.
--| When the value goes away before the command ended, its programs are stopped. This happens even when the eval ends
--| with a panic or the host asks the VM to stop (`cl_vm_interrupt`). A thread that does not stop then, such as one in
--| a `@deinit` that runs to its end, gets `error.Interrupted` from the methods.
type Process:
    with NoCopy
    -id int

fn (&Process) @deinit():
    _proc_free(self.id)

--| Returns the next line that the last stage wrote to stdout, without its line break (`\n` or `\r\n`), or `none`
--| when the output ended. Waits until a whole line or the end comes.
--| Returns `error.TimedOut` when the time limit passed, and `error.TooBig` for a line over 10 MiB.
fn (&Process) read_line() -> CmdError!?str:
    raw := self.op(0)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    if raw.code == 0:
        return none
    return raw.out

--| Returns the lines that the last stage writes to stdout, for `for`. An error of `read_line` ends the loop and runs
--| its `else |err|:` block:
--| ```cy
--| for p.lines() |line|:
--|     print(line)
--| else |err|:
--|     eprint('stopped: %{err}')
--| ```
fn (&Process) lines() -> ProcessLines:
    return {id: self.id}

--| The lines of a `Process`, for `for`. They are read from the `Process` that `lines` was called on, while that is
--| alive.
type ProcessLines:
    -id int

fn (&ProcessLines) iterator() -> int:
    return 0

fn (&ProcessLines) next(count &int) -> CmdError!?str:
    raw := proc_op(self.id, 0)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    if raw.code == 0:
        return none
    count.* += 1
    return raw.out

--| Returns the rest of what the last stage writes to stdout, until its end.
--| Returns `error.TimedOut` when the time limit passed, and `error.TooBig` when the rest is over 10 MiB.
fn (&Process) read_all() -> CmdError!str:
    raw := self.op(1)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return raw.out

--| Waits for the command to end. stdout that was not read is read and dropped, so that a program does not wait for
--| room in a full pipe.
--| Returns `error.ExitStatus` when a stage ends with an exit code other than 0 or is stopped by a signal, including
--| one from `kill`. Returns `error.TimedOut` when the time limit passed. Waiting again returns the same.
fn (&Process) wait() -> RunError!void:
    code := self.wait_code()!
    if code != 0:
        return error.ExitStatus

--| Like `wait`, but returns the exit code instead of `error.ExitStatus`. The code is 0 when every stage succeeded,
--| and otherwise that of the last stage that failed. For a stage that a signal stopped it is 128 plus the signal
--| number.
fn (&Process) wait_code() -> CmdError!int:
    raw := self.op(2)
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return raw.code

--| Returns the process id of the last stage. The id stays the same after the program ended, and may name another
--| process by then.
fn (&Process) pid() -> int:
    return self.op(4).code

--| Stops the programs that still run (`SIGKILL`, `TerminateProcess`). Does nothing after they ended.
--| After a kill, `read_line` returns what they wrote before, and `wait` returns `error.ExitStatus`.
fn (&Process) kill():
    _ = self.op(3)

-fn (&Process) op(op int) -> CmdRaw:
    return proc_op(self.id, op)

--| The size of the terminal that `Cmd.start_pty` makes, in columns and rows. Each is from 1 to 65535.
type PtyOptions:
    cols int = 80
    rows int = 24

--| Starts the command with a pseudo terminal of 80 columns and 24 rows. See `start_pty(opts)`.
#[runs_script]
fn (&Cmd) start_pty() -> CmdError!Pty:
    return self.start_pty(PtyOptions{})

--| Starts the command with a new pseudo terminal as its stdin, stdout and stderr, and returns it while it runs. The
--| program sees a terminal (`isatty`), so it prints prompts, colors and progress as it does for a person, and reads
--| what `Pty.write` types. Like Python's `pty.spawn`, Node's `node-pty` and Rust's `portable-pty`.
--| The terminal is left as a terminal starts: it echoes what is written, and a line break of the program comes as
--| `\r\n`. stdout and stderr are one stream. `TERM` is `xterm-256color`, because this terminal and not that of this
--| process is the one of the program. `env('TERM', ...)` sets another. The directory and the other variables are those
--| of `dir` and `env`, and the time limit of `timeout` counts from this call.
--| The program is in a session and process group of its own, with the terminal as its controlling terminal.
--| Returns `error.InvalidArgument` for a command with more than one stage (`pipe`), for a stream that a method sent to
--| text or a file (`stdin`, `stdin_file`, `stdout_file`, `stderr_file`, `stderr_to_stdout`, ...), and for a size out of
--| range. Returns the errors of `run` when the program cannot be started, and `error.Unsupported` in wasm.
--| On Windows the terminal is a pseudo console (ConPTY, Windows 10 1809 and later; `error.Unsupported` before). It
--| sends escape sequences of its own, such as clearing the screen, and a size is at most 32767. The program must be
--| an `.exe` or `.com`: a batch file is `error.InvalidArgument`, since `cmd.exe` would take the arguments apart with
--| its own rules. Run `os.cmd({'cmd', '/c', ...})` for one. `kill` ends the program with code 1, and Ctrl-C reaches
--| it as `CTRL_C_EVENT`, also when this process was started with Ctrl-C ignored.
--| Sample usage:
--| ```cy
--| t := os.cmd({'python3', '-q'}).start_pty({cols: 100, rows: 30})!
--| t.write('print(6 * 7)\n')!
--| t.write('exit()\n')!
--| out := t.read_all()!
--| t.wait()!
--| ```
#[runs_script]
fn (&Cmd) start_pty(opts PtyOptions) -> CmdError!Pty:
    if self.stages.len() != 1 or self.in_io != 0 or self.out_io != 0 or self.stages[0].err_io != 0:
        return error.InvalidArgument
    if self.limit_ms < 0:
        return error.InvalidArgument
    stage := self.stages[0]
    size := []int{opts.cols, opts.rows, self.limit_ms}
    -- The start waits for the `execve` of the program.
    c.blocking_begin()
    raw := _pty_start(stage.args.span(), stage.dir, stage.env.span(), size.span())
    c.blocking_end()
    if raw.fail != 0:
        return cmd_error(raw.fail)
    return {id: raw.code, fd: _pty_op(raw.code, 0, 0, 0).code}

--| A program that runs with a pseudo terminal, which `Cmd.start_pty` returns. What it writes is read with `read`, what
--| it reads is written with `write`, and `wait` or `wait_code` waits for its end.
--| When the value goes away while the program runs, the terminal is hung up and the process group of the program is
--| stopped (`SIGKILL`). This happens even when the eval ends with a panic or the host asks the VM to stop
--| (`cl_vm_interrupt`). Once `wait` saw the end of the program, only the hangup reaches the processes that it left
--| behind, since its process id may name another process by then. In a fiber only the fiber waits, as for `net`.
type Pty:
    with NoCopy
    -id int
    -- The master side, for a fiber to wait on.
    -fd int

fn (&Pty) @deinit():
    _pty_free(self.id)

--| Returns what the program wrote since the last read, at most 64 KiB, or `none` when the output ended. On macOS it
--| ends when the program ends. On Linux it ends when every process that has the terminal closed it, so a process
--| that the program left behind keeps it open. Waits until something comes. A chunk can end inside a UTF-8
--| sequence, so join the chunks before looking at characters.
--| Returns `error.TimedOut` when the time limit of the command passed, and stops the program then.
#[runs_script]
fn (&Pty) read() -> CmdError!?str:
    while:
        raw := self.read_part(PtyLookMs)
        if raw.fail != 0:
            return cmd_error(raw.fail)
        if raw.code == 0:
            return none
        if raw.out.len() > 0:
            return raw.out

--| Like `read()`, but waits at most `timeout` and returns `''` when nothing came by then. A `timeout` of 0 takes only
--| what is already there. This is what a loop that waits for a prompt needs.
#[runs_script]
fn (&Pty) read(timeout Duration) -> CmdError!?str:
    secs := timeout.secs()
    end := if (timeout.is_negative()) @mono_ns() else if (secs >= 4_000_000_000) 9_000_000_000_000_000_000 else @mono_ns() + secs * 1_000_000_000 + timeout.subsec_nanos()
    while:
        left := end - @mono_ns()
        var ms int = 0
        if left > 0:
            ms = (left + 999_999) / 1_000_000
            if ms > PtyLookMs:
                ms = PtyLookMs
        raw := self.read_part(ms)
        if raw.fail != 0:
            return cmd_error(raw.fail)
        if raw.code == 0:
            return none
        if raw.out.len() > 0:
            return raw.out
        if left <= 0:
            return ''

--| Returns the rest of what the program writes, until the output ends.
--| Returns `error.TimedOut` when the time limit of the command passed, and `error.TooBig` when the rest is over
--| 10 MiB.
#[runs_script]
fn (&Pty) read_all() -> CmdError!str:
    var parts []str = {}
    var n int = 0
    while self.read()! |chunk|:
        n += chunk.len()
        if n > PtyReadAllMax:
            return error.TooBig
        parts += chunk
    return parts.join('')

--| Writes `text` to the terminal, as if it was typed, and waits until all of it was taken. A line goes to a program
--| that reads lines when it ends with `\n` (or `\r`). While it waits for room, what the program writes is kept for the
--| next reads, so a long input does not stall on output that nobody read yet. The echo of a long input can be cut
--| short by the terminal. `'\x03'` is Ctrl-C, which the terminal turns into `SIGINT` for the
--| program, and `'\x04'` at the start of a line is Ctrl-D, the end of the input.
--| Returns `error.BrokenPipe` when the terminal was hung up or a read found the end of the output, `error.TimedOut` when the time limit of the command
--| passed, and `error.TooBig` when the output kept meanwhile is over 10 MiB.
#[runs_script]
fn (&Pty) write(text str) -> CmdError!void:
    var rest str = text
    while rest.len() > 0:
        raw := self.write_part(rest)
        if raw.fail == 0 and raw.code == 0 and @in_fiber() and self.fd >= 0:
            -- Room or output: the host function keeps output that fills the terminal for the reads.
            await_fd_up_to(self.fd, PtyPollIn || PtyPollOut, PtyLookMs * 1_000_000)
            continue
        if raw.fail != 0:
            return cmd_error(raw.fail)
        rest = rest[raw.code..]

--| Sets the size of the terminal to `cols` columns and `rows` rows. The foreground process group of the terminal gets
--| `SIGWINCH`, so that a full screen program draws itself again. Returns `error.InvalidArgument` for a size out of
--| range (1 to 65535).
fn (&Pty) resize(cols int, rows int) -> CmdError!void:
    raw := _pty_op(self.id, 4, cols, rows)
    if raw.fail != 0:
        return cmd_error(raw.fail)

--| Waits for the program to end. Output that was not read is read and dropped, so that the program does not wait for
--| room in the terminal. It returns when the program ends, even when a process that it started holds the terminal on.
--| Returns `error.ExitStatus` when the program ends with an exit code other than 0 or is stopped by a signal,
--| including one from `kill`, and `error.TimedOut` when the time limit of the command passed. Waiting again returns
--| the same.
#[runs_script]
fn (&Pty) wait() -> RunError!void:
    code := self.wait_code()!
    if code != 0:
        return error.ExitStatus

--| Like `wait`, but returns the exit code instead of `error.ExitStatus`. For a program that a signal stopped it is 128
--| plus the signal number.
#[runs_script]
fn (&Pty) wait_code() -> CmdError!int:
    var ended bool = false
    while:
        st := _pty_op(self.id, 2, 0, 0)
        if st.fail != 0:
            return cmd_error(st.fail)
        if st.code >= 0:
            -- What is still there is dropped without waiting, up to 10 MiB, since a process that the program left
            -- behind could write on without end.
            var dropped int = 0
            while !ended and dropped < PtyReadAllMax:
                raw := self.read_part(0)
                if raw.fail != 0 or raw.code == 0 or raw.out.len() == 0:
                    break
                dropped += raw.out.len()
            return st.code
        if !ended:
            raw := self.read_part(PtyEndLookMs)
            if raw.fail != 0:
                return cmd_error(raw.fail)
            if raw.code == 0:
                ended = true
        else @in_fiber():
            @fiber_sleep(PtyEndLookMs * 1_000_000)
        else:
            sleep(PtyEndLookMs * 1_000_000) !else: pass

--| Returns the process id of the program. It is also the id of its process group and its session.
fn (&Pty) pid() -> int:
    return _pty_op(self.id, 1, 0, 0).code

--| Stops the process group of the program (`SIGKILL`). Does nothing after the program ended and was waited for.
--| After a kill, `read` returns what came before, and `wait` returns `error.ExitStatus`.
fn (&Pty) kill():
    _ = _pty_op(self.id, 3, 0, 0)

-- One part of a write: what the terminal takes now. Outside a fiber it waits up to 100 ms for room.
-fn (&Pty) write_part(text str) -> CmdRaw:
    if @in_fiber():
        return _pty_write(self.id, text, 0)
    c.blocking_begin()
    raw := _pty_write(self.id, text, PtyLookMs)
    c.blocking_end()
    return raw

-- One part of a read: what is there, waiting up to `ms` when nothing is. Outside a fiber the wait is in the host
-- function, at most 100 ms, so that the loop of the caller looks at the stop request of the VM.
#[runs_script]
-fn (&Pty) read_part(ms int) -> CmdRaw:
    if @in_fiber():
        raw := _pty_read(self.id, 0)
        if raw.fail != 0 or raw.code == 0 or raw.out.len() > 0 or ms == 0:
            return raw
        if self.fd >= 0:
            await_fd_up_to(self.fd, PtyPollIn, ms * 1_000_000)
        else:
            -- Windows: no descriptor to wait on, so the fiber looks again after a while.
            @fiber_sleep(if (ms < PtyFiberLookMs) ms * 1_000_000 else PtyFiberLookMs * 1_000_000)
        return _pty_read(self.id, 0)
    c.blocking_begin()
    raw := _pty_read(self.id, ms)
    c.blocking_end()
    return raw

-- The longest that one wait for the terminal lasts, in ms.
-const PtyLookMs = 100
-- How often a fiber looks at the terminal on Windows, in ms.
-const PtyFiberLookMs = 10
-- How often `wait_code` looks whether the program ended once the output ended, in ms.
-const PtyEndLookMs = 10
-const PtyReadAllMax = 10 * 1024 * 1024
-- `POLLIN` and `POLLOUT`, the same on Linux and macOS.
-const PtyPollIn = 1
-const PtyPollOut = 4

#[bind] -fn _pty_start(args [&]str, dir str, envs [&]str, opts [&]int) -> CmdRaw
#[bind] -fn _pty_read(id int, ms int) -> CmdRaw
#[bind] -fn _pty_write(id int, text str, ms int) -> CmdRaw
#[bind] -fn _pty_op(id int, op int, a int, b int) -> CmdRaw
#[bind] -fn _pty_free(id int)

-- As in `cmd_run`, the loop lets the VM stop when the host function returns `CmdFail.interrupted`.
-fn proc_op(id int, op int) -> CmdRaw:
    while:
        raw := _proc_op(id, op)
        if raw.fail != 11:
            return raw

#[bind] -fn _proc_op(id int, op int) -> CmdRaw

#[bind] -fn _proc_free(id int)

-- Registers a cleanup that closes the handle `fd` when the value that holds it is swept without `@deinit`.
-- Returns its id, or 0 when there is none.
#[bind] -fn _fd_guard(fd int) -> int

-- As `_fd_guard`, for a value that is sent to the thread `dst`. A panic of `dst` runs the cleanup, and a panic of
-- this thread does not.
#[bind] -fn _fd_guard_for(dst Thread, fd int) -> int

#[bind] -fn _fd_unguard(id int)

-- For `net`: `_fd_guard`, `_fd_guard_for` and `_fd_unguard` for a socket.
#[bind] fn _socket_guard(sock int) -> int

#[bind] fn _socket_guard_for(dst Thread, sock int) -> int

#[bind] fn _socket_unguard(id int)

-type CmdRaw:
    out  str
    err  str
    code int
    fail int

-- `fail` is the `CmdFail` of `os.zig`.
-fn cmd_error(fail int) -> CmdError:
    if fail == 4:
        return error.TooBig
    return os_error(fail)

-- The OS error of a `CmdFail` other than `too_big` (4). A call on stdin never fails with `too_big`.
-fn os_error(fail int) -> Error:
    switch fail:
        case 1: return error.NotFound
        case 2: return error.PermissionDenied
        case 3: return error.InvalidArgument
        case 5: return error.NotADirectory
        case 6: return error.IsADirectory
        case 7: return error.TooManyOpenFiles
        case 8: return error.OutOfMemory
        case 10: return error.TimedOut
        -- 11 never comes here: the loops of `cmd_run` and `proc_op` stop at their checkpoint.
        case 12: return error.Interrupted
        case 15: return error.BrokenPipe
        case 16: return error.Unsupported
        else: return error.Unknown

#[bind] -fn _cmd_run(args [&]str, counts [&]int, dirs [&]str, envs [&]str, errs [&]str, texts [&]str, opts [&]int,
    mode int) -> CmdRaw

--| Exits the program with a status code.
fn exit(status int) -> never:
    -- A terminal in the raw mode of `term.raw` goes back as it was: the `@deinit` of its value does not run.
    _restore_terminal()
    #if meta.system() == .windows:
        kernel32.ExitProcess(r32(status))
    #else:
        lc.exit(c_int(status))

--| Checks whether the file at the given `path` exists.
fn file_exists(path str) -> bool:
    access_file(path, AccessExists) !else:
        return false
    return true

--| Returns the info of the file at `path`. A link is followed: the info is that of what it points to, and a link that
--| points nowhere is `error.NotFound`. `link_info` returns the info of the link itself.
fn file_info(path str) -> Error!FileInfo:
    cpath := str.initz(path)
    #if meta.system() == .linux:
        return linux.file_info(cpath.ptr)

    #else meta.system() == .macos:
        cstat := lc.Stat{}
        if lc.stat(cpath.ptr, &cstat) != 0:
            return last_error()
        return file_info(&cstat)

    #else meta.system() == .windows:
        return windows.pathInfo(path, true)

    #else:
        panic('`file_info` is not supported on this platform.')

#[cond=meta.system() != .windows]
fn file_info(stat Ptr[lc.Stat]) -> FileInfo:
    var res FileInfo = undef
    #if meta.system() == .macos:
        res = macos.fromStat(stat)
    #else:
        panic('`file_info` is not supported on this platform.')
    return res

--| Frees the memory located at `ptr`.
fn free(ptr Ptr[void]):
    #if meta.system() == .windows:
        heap := kernel32.GetProcessHeap()
        _ = kernel32.HeapFree(heap, 0, ptr)
    #else:
        lc.free(ptr)

--| Returns the error of the last failed OS call, from `errno` (POSIX) or `GetLastError` (Windows). Read it right
--| after the call, since a later call can change it. `last_os_error` returns the code itself.
fn last_error() -> Error:
    #if meta.system() == .windows:
        return windows.fromWin32Error()
    #else:
        return from_errno(int(lc.errno()))

--| Returns the code of the last failed OS call: `errno` (POSIX) or `GetLastError` (Windows).
fn last_os_error() -> int:
    #if meta.system() == .windows:
        return int(kernel32.GetLastError())
    #else:
        return int(lc.errno())

--| Converts a Windows error code (`GetLastError`) to the standard error name. See `from_errno`.
--| On other platforms it returns `error.Unknown`.
fn from_win32_error(code int) -> Error:
    #if meta.system() == .windows:
        return windows.from_win32_error(code)
    #else:
        return error.Unknown

--| Converts an `errno` code to the standard error name. A code without a name gives `error.Unknown`, and so does
--| every code on Windows.
--| The names are those of `os.Error`, the same on every platform. Use `from_win32_error` for Windows codes.
fn from_errno(code int) -> Error:
    #if meta.system() == .windows:
        return error.Unknown
    #else:
        -- An `errno` is a C `int`. A code outside its range has no name.
        if code < -0x80000000 or code > 0x7fffffff:
            return error.Unknown
        e := lc.c_int(code)
        if e == lc.ENOENT: return error.NotFound
        if e == lc.EPERM or e == lc.EACCES: return error.PermissionDenied
        if e == lc.EEXIST: return error.AlreadyExists
        if e == lc.ENOTDIR: return error.NotADirectory
        if e == lc.EISDIR: return error.IsADirectory
        if e == lc.ENOSPC: return error.NoSpace
        if e == lc.EROFS: return error.ReadOnly
        if e == lc.EMFILE or e == lc.ENFILE: return error.TooManyOpenFiles
        if e == lc.EBUSY: return error.Busy
        if e == lc.EXDEV: return error.CrossesDevices
        if e == lc.EINTR: return error.Interrupted
        if e == lc.EPIPE: return error.BrokenPipe
        if e == lc.ENOMEM: return error.OutOfMemory
        if e == lc.EINVAL or e == lc.EBADF or e == lc.EFAULT: return error.InvalidArgument
        #if meta.system() == .macos:
            if e == lc.macos.ENOTEMPTY: return error.DirectoryNotEmpty
            if e == lc.macos.ENAMETOOLONG: return error.NameTooLong
            if e == lc.macos.EAGAIN: return error.WouldBlock
            if e == lc.macos.ETIMEDOUT: return error.TimedOut
            if e == lc.macos.ECONNREFUSED: return error.ConnectionRefused
            if e == lc.macos.ECONNRESET or e == lc.macos.ECONNABORTED or e == lc.macos.ENOTCONN: return error.ConnectionReset
            if e == lc.macos.EADDRINUSE: return error.AddressInUse
            -- `EADDRNOTAVAIL`: an address that is not of this computer (`listen`), or none to connect from.
            if e == lc.macos.ENETUNREACH or e == lc.macos.EHOSTUNREACH or e == lc.macos.EADDRNOTAVAIL: return error.Unreachable
            if e == lc.macos.ENOSYS or e == lc.macos.ENOTSUP: return error.Unsupported
        #else meta.system() == .linux:
            if e == lc.linux.ENOTEMPTY: return error.DirectoryNotEmpty
            if e == lc.linux.ENAMETOOLONG: return error.NameTooLong
            if e == lc.linux.EAGAIN: return error.WouldBlock
            if e == lc.linux.ETIMEDOUT: return error.TimedOut
            if e == lc.linux.ECONNREFUSED: return error.ConnectionRefused
            if e == lc.linux.ECONNRESET or e == lc.linux.ECONNABORTED or e == lc.linux.ENOTCONN: return error.ConnectionReset
            if e == lc.linux.EADDRINUSE: return error.AddressInUse
            -- `EADDRNOTAVAIL`: an address that is not of this computer (`listen`), or none to connect from.
            if e == lc.linux.ENETUNREACH or e == lc.linux.EHOSTUNREACH or e == lc.linux.EADDRNOTAVAIL: return error.Unreachable
            if e == lc.linux.ENOSYS or e == lc.linux.ENOTSUP: return error.Unsupported
        return error.Unknown

--| Returns an environment variable by key, or `none` when it is not set. A variable that is set to nothing is `''`.
--| On Windows a value that is not valid UTF-16 is `none` too.
fn get_env(key str) -> ?str:
    #if meta.system() == .windows:
        return windows.getEnvWindows(key)
    #else:
        ckey := str.initz(key)
        cval := lc.getenv(ckey.ptr)
        if cval == none:
            return none
        return c.from_strz(cval)

--| Returns all environment variables as a map. It works only on Windows and panics on the other platforms.
fn get_env_all() -> ^Map[str, str]:
    #if meta.system() == .windows:
        return windows.getEnvAllWindows()
    #else:
        panic('`get_env_all` is not supported on this platform.')

--| Allocates `size` bytes of memory and returns a pointer.
fn malloc(size int) -> Error!Ptr[void]:
    #if meta.system() == .windows:
        heap := kernel32.GetProcessHeap()
        ptr := kernel32.HeapAlloc(heap, 0, size)
        if ptr == none:
            return windows.fromWin32Error()
        return ptr
    #else:
        ptr := lc.malloc(size)
        if ptr == none:
            return last_error()
        return ptr

--| Returns the name of this computer, as `hostname` prints it (`COMPUTERNAME` on Windows), or `''` when the system
--| does not tell. Like Node's `os.hostname()` and Python's `socket.gethostname()`.
fn hostname() -> str:
    #if meta.system() == .windows:
        return get_env('COMPUTERNAME') ?else ''
    #else:
        return _hostname()

--| A signal that a `Trap` catches and `send_signal` sends. On Windows only `interrupt` comes, from Ctrl-C and
--| Ctrl-Break.
--| The names say what the POSIX signal is for:
--| - `interrupt`: SIGINT (Ctrl-C)
--| - `terminate`: SIGTERM (what `kill` and a service manager send)
--| - `hangup`: SIGHUP
--| - `quit`: SIGQUIT (Ctrl-\\)
--| - `user1` and `user2`: SIGUSR1 and SIGUSR2
--| - `window_change`: SIGWINCH (the terminal changed size)
type Signal enum:
    case interrupt
    case terminate
    case hangup
    case quit
    case user1
    case user2
    case window_change

--| Catches `signals` while the returned `Trap` lives. The signals no longer end the process. The script asks for them
--| with `try_wait` or waits for one with `wait`. When the `Trap` goes away, they act as before it.
--| A shell's `trap`, Go's `signal.Notify` and Node's `process.on('SIGINT')` do the same. A loop that ends at a
--| signal:
--| ```cy
--| trap := os.trap({.interrupt, .terminate})
--| while trap.try_wait() == none:
--|     work()
--| save_state()
--| ```
fn trap(signals [&]Signal) -> Trap:
    var mask int = 0
    for signals |sig|:
        mask = mask || (1 << int(sig))
    return {id: _trap_new(mask)}

--| The caught signals, which `os.trap` returns. Each `Trap` gets every signal of its own that comes after it was
--| made, even when another `Trap` catches the same signal.
type Trap:
    with NoCopy
    -id int

fn (&Trap) @deinit():
    _trap_free(self.id)

--| Returns the next signal that came and was not taken yet, or `none`. Does not wait. A signal that came twice is
--| returned twice.
fn (&Trap) try_wait() -> ?Signal:
    return self.wait_up_to(0)

--| Waits for the next signal and returns it. The wait stops for `cl_vm_interrupt`. In a fiber only the fiber waits,
--| and it looks for a signal every 20 ms.
#[runs_script]
fn (&Trap) wait() -> Signal:
    if @in_fiber():
        while:
            if self.try_wait() |sig|:
                return sig
            @fiber_sleep(TrapLookNs)
    while:
        got := _trap_wait(self.id, -1)
        if got >= 0:
            return Signal.cases()[got]
        if got == -3:
            panic('The `Trap` is gone.')

--| Waits up to `timeout` for the next signal and returns it, or `none` when none came. Sleeps as `time.sleep` does,
--| but wakes for a signal. With a `timeout` of 0 or less it does not wait, like `try_wait`.
--| ```cy
--| for:
--|     check()
--|     if trap.wait(time.minutes(1)) |sig|:
--|         print('stopped by %{sig}')
--|         break
--| ```
#[runs_script]
fn (&Trap) wait(timeout Duration) -> ?Signal:
    if timeout.is_negative():
        return self.wait_up_to(0)
    if @in_fiber():
        -- Saturated: the end of the longest `Duration` is past the range of `int` nanoseconds.
        secs := timeout.secs()
        end := if (secs >= 4_000_000_000) 9_000_000_000_000_000_000 else @mono_ns() + secs * 1_000_000_000 + timeout.subsec_nanos()
        while:
            if self.try_wait() |sig|:
                return sig
            left := end - @mono_ns()
            if left <= 0:
                return none
            @fiber_sleep(if (left < TrapLookNs) left else TrapLookNs)
    -- Rounded up to whole milliseconds. The longest `Duration` is about 3 * 10^14 of them, which an `int` holds.
    return self.wait_up_to(timeout.secs() * 1000 + (timeout.subsec_nanos() + 999_999) / 1_000_000)

-- How often a fiber that waits for a signal looks.
-const TrapLookNs = 20_000_000

-fn (&Trap) wait_up_to(ms int) -> ?Signal:
    while:
        got := _trap_wait(self.id, ms)
        if got >= 0:
            return Signal.cases()[got]
        if got == -1:
            return none
        if got == -3:
            panic('The `Trap` is gone.')

--| Returns the id of this process. Like Python's `os.getpid()` and Node's `process.pid`.
fn pid() -> int:
    return _pid()

--| Sends `signal` to the process `pid`, like Python's `os.kill` and Go's `Process.Signal`.
--| On Windows only `terminate` can be sent, and it ends the process at once (exit code 143). The others are
--| `error.Unsupported`.
--| Returns an error in these cases:
--| - `error.NotFound` when there is no such process
--| - `error.PermissionDenied` when it belongs to another user
--| - `error.InvalidArgument` when `pid` is over 2^31 - 1, or is 0 or less (POSIX `kill` would send to a group of
--|   processes)
fn send_signal(pid int, signal Signal) -> Error!void:
    if pid <= 0 or pid > 0x7fffffff:
        return error.InvalidArgument
    code := _send_signal(pid, int(signal))
    if code == 0:
        return
    if code == -1:
        return error.Unsupported
    if code == -2:
        return error.NotFound
    #if meta.system() == .windows:
        return from_win32_error(code)
    #else:
        if code == 3:
            return error.NotFound
        return from_errno(code)

--| Watches the files at `path` for changes. `path` is a single file or a directory. Everything under a directory is
--| watched too, unless `{recursive: false}` is given.
--| `wait` returns the changes that came since, in a batch. Python's `watchfiles`, chokidar and Go's `fsnotify` are
--| similar. A program that runs again when a file changes:
--| ```cy
--| w := os.watch('src')!
--| for:
--|     changes := w.wait()!
--|     for changes |c|:
--|         print('%{c.kind} %{c.path}')
--|     rebuild()
--| ```
--| A `path` that is not there is `error.NotFound`. Linux limits how many directories a user can watch
--| (`/proc/sys/fs/inotify/max_user_watches`), and a large tree past the limit is `error.NoSpace`. On WebAssembly the
--| result is `error.Unsupported`.
fn watch(path str) -> Error!Watcher:
    return watch(path, {})

fn watch(path str, opts WatchOptions) -> Error!Watcher:
    id := _watch_new(path, if (opts.recursive) 1 else 0)
    if id < 0:
        return watch_error(-id)
    var debounce int = 0
    if !opts.debounce.is_negative():
        debounce = if (opts.debounce.secs() >= 1) 1_000_000_000 else opts.debounce.subsec_nanos()
    return {id: id, root: path, is_file: _watch_is_file(id) == 1, fd: _watch_fd(id), debounce: debounce}

--| How `os.watch` watches.
type WatchOptions:
    --| Whether the directories under a directory are watched too. A watch of a file sees that file only.
    recursive bool = true
    --| How long `wait` waits after a change for more of them, which come in the same batch. An editor that saves a
    --| file writes and renames it, and a build writes many files.
    --| The batch ends when no change came for this long, or a second after its first change when they go on. A value
    --| over a second counts as a second. With 0, `wait` returns the changes as soon as they come.
    debounce Duration = _duration(0, 50_000_000)

--| What happened to a path.
type ChangeKind enum:
    --| It was made, or moved here.
    case created
    --| Its content or its attributes changed. A file that was removed and made again in one batch is `modified`. An
    --| editor that saves by renaming a new file over the old one gives `created`, so take both kinds for a save.
    case modified
    --| It was removed, or moved away. A path that was made and removed in one batch is left out, but
    --| on macOS it can come as `removed`.
    case removed
    --| The system lost changes because too many came at once. `path` is the watched path: look at it again.
    case rescan

--| A change that `Watcher.wait` returns.
type Change:
    kind ChangeKind
    --| The path that changed: the watched path joined with the name under it. It is relative when the watched path
    --| is. When the watched path itself was removed, it is the watched path.
    path str

--| A running watch, which `os.watch` returns. It stops when the `Watcher` goes away.
type Watcher:
    with NoCopy
    -id int
    -root str
    -is_file bool
    -- A file descriptor that is readable when changes came, -1 on Windows.
    -fd int
    -- `WatchOptions.debounce` in nanoseconds.
    -debounce int

fn (&Watcher) @deinit():
    _watch_free(self.id)

--| Waits for changes and returns them, at least one, in the order they first came. A path comes once, with what
--| happened to it in the end. The wait stops for `cl_vm_interrupt`. In a fiber only the fiber waits.
#[runs_script]
fn (&Watcher) wait() -> Error![]Change:
    return self.collect(-1)!.?

--| Waits up to `timeout` for changes and returns them, or `none` when none came. When a batch started within
--| `timeout`, the call waits for the end of the batch.
#[runs_script]
fn (&Watcher) wait(timeout Duration) -> Error!?[]Change:
    if timeout.is_negative():
        return self.collect(0)
    secs := timeout.secs()
    return self.collect(if (secs >= 4_000_000_000) 4_000_000_000_000_000_000 else secs * 1_000_000_000 + timeout.subsec_nanos())

--| Returns the changes that came, or `none`. Does not wait, not even for the rest of a batch.
#[runs_script]
fn (&Watcher) try_wait() -> Error!?[]Change:
    return self.collect(0)

-- The longest wait in one call of `_watch_read`, and the time between two looks of a fiber on Windows.
-const WatchSliceNs = 100_000_000
-const WatchFiberLookNs = 20_000_000
-- The longest batch.
-const WatchBatchNs = 1_000_000_000

-- Waits up to `ns` (forever when negative) for a change, and then for the end of the batch.
#[runs_script]
-fn (&Watcher) collect(ns int) -> Error!?[]Change:
    var kinds Map[str, ChangeKind] = {}
    var order []str = {}
    start := @mono_ns()
    var first int = -1
    var last int = 0
    while:
        now := @mono_ns()
        var wait_ns int = 0
        if first < 0:
            if ns >= 0 and now - start >= ns:
                return none
            wait_ns = if (ns < 0 or ns - (now - start) > WatchSliceNs) WatchSliceNs else ns - (now - start)
        else:
            quiet := last + self.debounce
            cap := first + WatchBatchNs
            stop := if (quiet < cap) quiet else cap
            if ns == 0 or now >= stop:
                if kinds.size() > 0:
                    var res []Change = {}
                    for order |p|:
                        if kinds.get(p) |k|:
                            res += Change{kind: k, path: p}
                            kinds.remove(p)
                    return res
                -- The changes cancelled each other out (made and removed), so the wait goes on.
                first = -1
                order = {}
                if ns >= 0 and now - start >= ns:
                    return none
                continue
            wait_ns = stop - now
        raw := self.read(wait_ns)!
        if raw.len() == 0:
            if ns == 0 and first < 0:
                return none
            continue
        got := @mono_ns()
        if first < 0:
            first = got
        last = got
        for raw.split('\x00') |line|:
            if line.len() == 0:
                continue
            p := self.change_path(line[1..])
            kind := switch line[0]:
                case 'c' => ChangeKind.created
                case 'm' => ChangeKind.modified
                case 'r' => ChangeKind.removed
                else => ChangeKind.rescan
            if kinds.get(p) |prev|:
                if prev == .created and kind == .removed:
                    kinds.remove(p)
                else prev == .created and kind == .modified:
                    pass
                else prev == .removed and kind == .created:
                    kinds[p] = .modified
                else prev == .rescan:
                    pass
                else:
                    kinds[p] = kind
            else:
                kinds[p] = kind
                order += p

-fn (&Watcher) change_path(rel str) -> str:
    if self.is_file or rel.len() == 0:
        return self.root
    if self.root.ends_with(path_sep) or self.root.ends_with('/'):
        return self.root + rel
    return self.root + path_sep + rel

-- The raw changes that came, waiting up to `ns` when none did.
#[runs_script]
-fn (&Watcher) read(ns int) -> Error!str:
    var got str = _watch_read(self.id, 0)
    if got.len() == 0 and ns > 0:
        if @in_fiber():
            if self.fd >= 0:
                await_fd_up_to(self.fd, ns)
            else:
                @fiber_sleep(if (ns < WatchFiberLookNs) ns else WatchFiberLookNs)
            got = _watch_read(self.id, 0)
        else:
            got = _watch_read(self.id, (ns + 999_999) / 1_000_000)
    if got.len() > 0 and got[0] == '!':
        return watch_error(int.parse(got[1..]) !else 14)
    return got

-- In a fiber: waits until `fd` is readable or `ns` passed.
#[runs_script]
-fn await_fd_up_to(fd int, ns int):
    await_fd_up_to(fd, 1, ns)

-- In a fiber: waits until `fd` is ready for `events` (`POLLIN` 1, `POLLOUT` 4) or `ns` passed.
#[runs_script]
-fn await_fd_up_to(fd int, events int, ns int):
    ready := Future(void)
    @fd_wait(as[&FutureValue[void]] ready.inner, fd, events)
    timer := Future(void)
    @timer_add(as[&FutureValue[void]] timer.inner, ns)
    var list [2]Ptr[void] = {as[Ptr[void]] ready.inner, as[Ptr[void]] timer.inner}
    _ = @await_any(as[Ptr[void]] &list, 2)

-- The `Fail` of `os_watch.zig`.
-fn watch_error(fail int) -> Error:
    return switch fail:
        case 1 => error.NotFound
        case 2 => error.PermissionDenied
        case 3 => error.InvalidArgument
        case 5 => error.NotADirectory
        case 7 => error.TooManyOpenFiles
        case 8 => error.OutOfMemory
        case 9 => error.NoSpace
        case 13 => error.Unsupported
        else => error.Unknown

#[bind] -fn _watch_new(path str, recursive int) -> int
#[bind] -fn _watch_free(id int)
#[bind] -fn _watch_fd(id int) -> int
#[bind] -fn _watch_is_file(id int) -> int
#[bind] -fn _watch_read(id int, ms int) -> str

#[bind] -fn _trap_new(mask int) -> int
#[bind] -fn _trap_free(id int)
#[bind] -fn _trap_wait(id int, ms int) -> int
#[bind] -fn _pid() -> int
#[bind] -fn _send_signal(pid int, sig int) -> int

--| Returns the home directory of the user: `HOME`, and on Windows `USERPROFILE`. Returns `none` when the variable is
--| not set or, outside Windows, is not an absolute path. Like Go's `os.UserHomeDir` and Node's `os.homedir()`.
fn home_dir() -> ?str:
    #if meta.system() == .windows:
        dir := get_env('USERPROFILE') ?else return none
        return if (dir.len() == 0) none else trim_seps(dir)
    #else:
        home := get_env('HOME') ?else return none
        return if (!home.starts_with('/')) none else trim_seps(home)

--| Returns the number of logical CPUs. On Linux it is the number that this process may run on, so `taskset` and a
--| container's `--cpuset-cpus` lower it, but a CPU quota (`--cpus`) does not. It is 1 when the system does not tell.
fn num_cpus() -> int:
    #if meta.system() == .macos:
        var count c.c_int = 0
        var count_len c.size_t = type.size(c.c_int)
        res := lc.macos.sysctlbyname('hw.logicalcpu', &count, &count_len, none, 0)
        if res == -1:
            return 1
        return count
    #else meta.system() == .linux:
        var cpu_set lc.cpu_set_t = undef
        if lc.linux.sched_getaffinity(0, type.size(lc.cpu_set_t), *cpu_set) != 0:
            return 1
        -- The set has one bit per CPU.
        count := 0
        for cpu_set |word|:
            rest := word
            while rest != 0:
                -- Clears the lowest bit that is set.
                rest = rest && (rest - 1)
                count += 1
        return count
    #else meta.system() == .windows:
        info := kernel32.SYSTEM_INFO{
            wProcessorArchitecture: undef, wReserved: undef, dwPageSize: undef,
            lpMinimumApplicationAddress: undef, lpMaximumApplicationAddress: undef,
            dwActiveProcessorMask: undef, dwNumberOfProcessors: undef,
            dwProcessorType: undef, dwAllocationGranularity: undef,
            wProcessorLevel: undef, wProcessorRevision: undef,
        }
        kernel32.GetSystemInfo(&info)
        return as[int] info.dwNumberOfProcessors
    #else:
        panic('`num_cpus` is not supported on this platform.')

--| Returns the seconds since the system started, as `uptime` tells, with the time that it slept. On Windows a shut
--| down with Fast Startup does not start it again.
--| Like Node's `os.uptime()` and psutil's `boot_time`.
--| Returns `error.Unsupported` where the system does not tell, as on WASI. So do `memory`, `process_memory` and
--| `disk_usage`, also on Linux without `/proc`.
fn uptime() -> Error!int:
    out := sys_info(0, '')!
    return out[0]

--| The memory of the machine, in bytes. See `memory`.
type Memory:
    --| All the memory.
    total int

    --| What programs can still get without swapping: Linux's `MemAvailable`, the free and inactive pages on macOS (as
    --| psutil counts them), and `ullAvailPhys` on Windows.
    available int

--| Returns the memory of the machine, like Node's `os.totalmem()` and `os.freemem()` and psutil's `virtual_memory`.
--| It is the memory of the machine, not the limit of a container.
fn memory() -> Error!Memory:
    out := sys_info(1, '')!
    return {total: out[0], available: out[1]}

--| Returns the memory that this process holds, in bytes: its resident set (RSS), the working set on Windows. Like
--| Node's `process.memoryUsage().rss` and psutil's `memory_info().rss`.
fn process_memory() -> Error!int:
    out := sys_info(2, '')!
    return out[0]

--| The space of a file system, in bytes. See `disk_usage`.
type DiskUsage:
    --| The size of the file system.
    total int

    --| The space that is not used.
    free int

    --| The space that this user can use. It is less than `free` when the system keeps some for root.
    available int

--| Returns the space of the file system that holds `path`, a file or a directory. Like Python's `shutil.disk_usage`
--| and Node's `fs.statfs`, with the numbers as bytes.
--| Returns an error in these cases:
--| - `error.NotFound` when `path` does not exist
--| - `error.PermissionDenied` when a directory on the way may not be searched
--| - `error.NotADirectory` when a part of `path` before the end is a file. Windows does not tell this from a path that
--|   does not exist, and gives `error.NotFound`, as `read_file` and `read_dir` do there. A file with a separator at
--|   the end, as `a.txt/`, is `error.NotADirectory` on every system.
--| - `error.InvalidArgument` when `path` has a NUL byte
fn disk_usage(path str) -> Error!DiskUsage:
    out := sys_info(3, path)!
    return {total: out[0], free: out[1], available: out[2]}

--| The load of the system: the average number of processes that ran or waited for a CPU over 1, 5 and 15 minutes.
--| On Linux those waiting for a disk count too. See `load_avg`.
type LoadAvg:
    one     float
    five    float
    fifteen float

--| Returns the load of the system, like Node's `os.loadavg()` and Python's `os.getloadavg()`, or `none` where the
--| system has none, as on Windows.
--| A load above `num_cpus()` means that processes wait for a CPU.
fn load_avg() -> ?LoadAvg:
    out := sys_info(5, '') !else return none
    return {one: float(out[0]) / 1000000.0, five: float(out[1]) / 1000000.0, fifteen: float(out[2]) / 1000000.0}

--| The user that runs the process. See `user`.
type User:
    --| The name of the user, or `''` when it is not known.
    name str

    --| The user and group ids, or `none` on Windows and WASI.
    uid ?int
    gid ?int

--| Returns the user that runs the process, like Node's `os.userInfo()` and Python's `getpass.getuser()`. The name is
--| the user database's (`getpwuid_r`) and, when it has none, as in a container with an unknown id, `USER` or
--| `LOGNAME`. On Windows it is `USERNAME`.
fn user() -> User:
    #if meta.system() == .windows:
        return {name: get_env('USERNAME') ?else '', uid: none, gid: none}
    #else:
        name := _user_name()
        if name.len() == 0:
            name = get_env('USER') ?else ''
        if name.len() == 0:
            name = get_env('LOGNAME') ?else ''
        out := sys_info(4, '') !else return {name: name, uid: none, gid: none}
        return {name: name, uid: out[0], gid: out[1]}

-fn sys_info(op int, path str) -> Error![]int:
    var out []int = {0, 0, 0}
    code := _sys_info(op, path, out.span())
    if code == 0:
        return out
    if code == -1:
        return error.Unsupported
    #if meta.system() == .windows:
        return from_win32_error(code)
    #else:
        return from_errno(code)

#[bind] -fn _sys_info(op int, path str, out [&]int) -> int
#[bind] -fn _user_name() -> str

fn open_dir(path str) -> Error!Dir:
    return open_dir(path, true)

--| Opens a directory at the given `path`. `iterable` indicates that the directory's entries can be iterated.
fn open_dir(path str, iterable bool) -> Error!Dir:
    #if meta.system() == .windows:
        -- Verify directory exists
        path16 := windows.pathToUtf16Le(path)!
        attrs := kernel32.GetFileAttributesW(path16.ptr)
        if attrs == kernel32.DWORD(4294967295):  -- INVALID_FILE_ATTRIBUTES
            return windows.fromWin32Error()
        if (attrs && win32.FILE_ATTRIBUTE_DIRECTORY) == 0:
            return error.NotADirectory

        -- On Windows, fd_t is void. We must provide fd field but it's unused.
        -- Return Dir directly (no local var) since Dir has NoCopy trait
        return Dir{fd: undef, path: path}

    #else:
        cpath := str.initz(path)
        fd := lc.open(cpath.ptr, lc.O_RDONLY || lc.O_DIRECTORY || lc.O_CLOEXEC, lc.mode_t(0))
        if fd == -1:
            return last_error()
        return {fd: fd, guard: _fd_guard(as[int] fd)}

--| Returns the current time in nanoseconds since the Epoch.
fn nano_time() -> Error!int:
    #if meta.system() == .macos:
        tp := lc.timespec{}
        if lc.clock_gettime(lc.macos.CLOCK_REALTIME, *tp) != 0:
            return last_error()
        return tp.sec * ns_per_s + tp.nsec
    #else meta.system() == .linux:
        tp := lc.timespec{}
        if lc.clock_gettime(lc.linux.CLOCK_REALTIME, *tp) != 0:
            return last_error() 
        return tp.sec * ns_per_s + tp.nsec
    #else meta.system() == .windows:
        ft := kernel32.FILETIME{dwLowDateTime: undef, dwHighDateTime: undef}
        kernel32.GetSystemTimeAsFileTime(&ft)
        -- FILETIME is 100-nanosecond intervals since Jan 1, 1601
        -- Unix epoch is Jan 1, 1970 = 116444736000000000 intervals
        intervals := (as[int] ft.dwHighDateTime << 32) || as[int] ft.dwLowDateTime
        unix_intervals := intervals - 116444736000000000
        return unix_intervals * 100  -- Convert to nanoseconds
    #else:
        panic('`nano_time` is not supported on this platform.')

--| Returns a high resolution timestamp: a relative up-time in nanoseconds.
fn now() -> Error!int:
    #if meta.system() == .macos:
        tp := lc.timespec{}
        if lc.clock_gettime(lc.macos.CLOCK_UPTIME_RAW, *tp) != 0:
            return last_error()
        return tp.sec * ns_per_s + tp.nsec

    #else meta.system() == .linux:
        tp := lc.timespec{}
        if lc.clock_gettime(lc.linux.CLOCK_BOOTTIME, *tp) != 0:
            return last_error()
        return tp.sec * ns_per_s + tp.nsec

    #else meta.system() == .windows:
        counter := windows.LARGE_INTEGER{QuadPart: 0}
        freq := windows.LARGE_INTEGER{QuadPart: 0}
        if kernel32.QueryPerformanceCounter(&counter) == windows.FALSE:
            return windows.fromWin32Error()
        if kernel32.QueryPerformanceFrequency(&freq) == windows.FALSE:
            return windows.fromWin32Error()
        -- Convert to nanoseconds avoiding overflow:
        -- Instead of (counter * ns_per_s) / freq which overflows,
        -- compute: secs * ns_per_s + (remainder * ns_per_s) / freq
        secs := counter.QuadPart / freq.QuadPart
        remainder := counter.QuadPart % freq.QuadPart
        return secs * ns_per_s + (remainder * ns_per_s) / freq.QuadPart

    #else:
        panic('`now` is not supported on this platform.')


fn open_file(path str) -> Error!File:
    return open_file(path, .read)

--| Opens a file at the given `path` with an `OpenMode`. The file must exist, except for `.append`, which creates it.
fn open_file(path str, mode OpenMode) -> Error!File:
    #if meta.system() == .windows:
        file := windows.open_file(path, mode)!
        file.guard = _fd_guard(as[int] file.fd)
        return file
    #else:
        pathz := str.initz(path)
        access := switch mode:
            case .read       => lc.O_RDONLY
            case .write      => lc.O_WRONLY
            case .read_write => lc.O_RDWR
            case .append     => lc.O_WRONLY || lc.O_APPEND || lc.O_CREAT
        fd := lc.open(pathz.ptr, access || lc.O_CLOEXEC, lc.DefaultFileMode)
        if fd == -1:
            return last_error()
        return {fd: fd, guard: _fd_guard(as[int] fd)}

--| Parses the command line arguments (`args()`) into options and other arguments.
--| `opts` are the names of the options without the hyphen: `-path` and `-path=a.txt` are the option `path`. A value
--| is joined with `=` (`-min=3`): `-min 3` gives `min` the value `''`.
--| Every other argument goes to `rest` in order, the script path first. `-` alone is such an argument, and so is a
--| number (`-5`, `-1e3`) unless `opts` names it. `--` ends the options: the arguments after it go to `rest` as they
--| are.
--| Any other argument that starts with `-` and is not in `opts` prints 'Unknown option `-x`.' with the options to
--| stderr and exits with status 2, like Python `argparse` and Go `flag`.
fn parse_args(opts []str) -> ArgsResult:
    return parse_args(opts, args())

--| Parses the arguments `cmd_args` instead of those of the program, by the rules of `parse_args` with `opts` alone.
--| Like Python `parse_args(args)` and Go `FlagSet.Parse`. `rest` gets the arguments that are not options, from the
--| first one.
fn parse_args(opts []str, cmd_args []str) -> ArgsResult:
    arg_opts := []ArgOption{}
    rest := []str{}

    only_rest := false
    for cmd_args |arg|:
        if only_rest:
            rest += arg
            continue
        if arg == '--':
            only_rest = true
            continue
        -- An empty argument (`''`) and `-` (often stdin) are not options.
        if arg.len() < 2 or arg[0] != '-':
            rest += arg
            continue
        name_pair := arg[1..]
        val := ''
        name_end := name_pair.len()
        if name_pair.index('=') |ii|:
            name_end = ii
            val = name_pair[ii+1..]
        name := name_pair[0..name_end]
        if opts.contains(name):
            arg_opts += {name: name, value: val}
            continue
        -- A negative number is an argument: `-5`, `-.5`, `-1e3`.
        if is_number_arg(arg):
            rest += arg
            continue
        unknown_option(arg, opts)

    return ArgsResult{
        opts: arg_opts,
        rest: rest,
    }

-fn is_number_arg(s str) -> bool:
    -- `-inf`, `-nan` and `-0x1p3` parse as floats but read as mistyped options.
    if s.len() < 2 or !((s[1] >= '0' and s[1] <= '9') or s[1] == '.'):
        return false
    if s.contains('x') or s.contains('X') or s.contains('_'):
        return false
    _ = float.parse(s) !else return false
    return true

-fn unknown_option(arg str, opts []str) -> never:
    shown := arg.escape()
    -- `--min=3` for `-min=3` (GNU style).
    if arg.starts_with('--'):
        name := arg[2..]
        if name.index('=') |i|:
            name = name[..i]
        if opts.contains(name):
            eprint('Unknown option `%{shown}`. Write `-%{name}` with one hyphen.')
            exit(2)
    if opts.len() == 0:
        eprint('Unknown option `%{shown}`. The script takes no options. Put `--` before arguments that start with `-`.')
    else:
        names := []str{}
        for opts |o|:
            names += '-' + o
        eprint('Unknown option `%{shown}`. Options: %{names.join(', ')}. Put `--` before arguments that start with `-`.')
    exit(2)

--| Returns the entries of the directory at `path`, sorted by name (byte order), without `.` and `..`. It lists one
--| directory. Use `Dir.walk` to go below it. For a large directory read one entry at a time with `Dir.iterator`.
fn read_dir(path str) -> Error![]DirEntry:
    dir := open_dir(path, true)!
    iter := dir.iterator()
    var entries []DirEntry = {}
    while iter.next(&dir)! |e|:
        entries += e
    entries.sort_by_key(|e| e.name)
    return entries

--| Reads the file at `path` as text. Returns an `os.Error`, or `error.Unicode` (`Utf8Error`) when the contents are
--| not valid UTF-8.
--| Read bytes with `read_file_bytes`.
fn read_file(path str) -> (Error || Utf8Error)!str:
    return str.from_utf8(read_file_bytes(path)!)

--| Reads the file contents from `path` as bytes.
fn read_file_bytes(path str) -> Error![]byte:
    file := open_file(path)!
    -- An opened file is never stdin, so its reads do not suspend a fiber. `File.read_all` is `#[runs_script]`, since
    -- a read of stdin can suspend one.
    res := []byte{}
    buf := [4096]byte(0)
    while:
        read := file.read_plain(buf[..])!
        if read == 0:
            return res
        res += buf[0..read]

--| Removes an empty directory at `path`.
fn remove_dir(path str) -> Error!void:
    #if meta.system() == .windows:
        path16 := windows.pathToUtf16Le(path)!
        if kernel32.RemoveDirectoryW(path16.ptr) == windows.FALSE:
            code := kernel32.GetLastError()
            attrs := windows.clearReadOnly(path16, code) ?else return windows.from_win32_error(int(code))
            if kernel32.RemoveDirectoryW(path16.ptr) == windows.FALSE:
                err := windows.fromWin32Error()
                _ = kernel32.SetFileAttributesW(path16.ptr, attrs)
                return err
    #else:
        cpath := str.initz(path)
        if lc.rmdir(cpath.ptr) != 0:
            return last_error()

--| Removes the directory at `path` and everything in it. It does not follow links. A link inside is removed, not what
--| it points to, and a link at `path` is removed itself, even with a trailing `/`.
--| An entry that another process removes in between is not an error. On another error the rest stays.
--| A file at `path` is `error.NotADirectory`. A root (`/`, `C:\`) or a path that ends with `.` or `..` is
--| `error.InvalidArgument`. A Windows share `\\server\share` is not taken for a root.
fn remove_dir_all(path str) -> Error!void:
    -- `lnk/` would name the directory behind a link. Without the trailing separators the link itself is removed.
    p := trim_seps(path)
    if p.len() == 0:
        return error.NotFound
    -- Refused: a root (`/`, `C:\`), and a drive (`C:`), whose entries a joined path would name from the root. `.` and
    -- `..` cannot be removed (`rmdir` refuses them), so they are refused here, before what is in them is removed.
    if is_root(p) or p == '.' or p == '..' or ends_with_dot_part(p):
        return error.InvalidArgument
    switch link_info(p)!.kind:
        case .directory:
            remove_tree(p)!
        case .sym_link:
            remove_link(p)!
        else:
            return error.NotADirectory

-- The path without trailing separators. A root keeps its separator (`/`, `C:\`).
-fn trim_seps(path str) -> str:
    end := path.len()
    while end > 0 and is_sep(path[end - 1]):
        end -= 1
    if end == 0:
        return if (path.len() == 0) path else path[..1]
    #if meta.system() == .windows:
        if end == 2 and path[1] == ':' and path.len() > 2:
            return path[..3]
    return path[..end]

-fn ends_with_dot_part(p str) -> bool:
    for {'.', '..'} |dots|:
        if p.ends_with(dots) and p.len() > dots.len() and is_sep(p[p.len() - dots.len() - 1]):
            return true
    return false

-fn is_root(p str) -> bool:
    if p.len() == 1 and is_sep(p[0]):
        return true
    #if meta.system() == .windows:
        if p.len() >= 2 and p[1] == ':' and (p.len() == 2 or (p.len() == 3 and is_sep(p[2]))):
            return true
    return false

-fn remove_tree(path str) -> Error!void:
    entries := read_dir(path) !else |err|:
        if err == error.NotFound:
            return
        return err
    for entries |e|:
        child := path + path_sep + e.name
        kind := e.kind
        if kind == .unknown:
            info := link_info(child) !else |err|:
                if err == error.NotFound:
                    continue
                return err
            kind = info.kind
        try:
            switch kind:
                case .directory: remove_tree(child)!
                case .sym_link:  remove_link(child)!
                else:            remove_file(child)!
        else |err|:
            if err != error.NotFound:
                return err
    remove_dir(path) !else |err|:
        if err != error.NotFound:
            return err

-- Removes a link without following it. On Windows a link to a directory is removed as a directory.
-fn remove_link(path str) -> Error!void:
    #if meta.system() == .windows:
        path16 := windows.pathToUtf16Le(path)!
        attrs := kernel32.GetFileAttributesW(path16.ptr)
        if attrs != kernel32.DWORD(4294967295) and (attrs && win32.FILE_ATTRIBUTE_DIRECTORY) != 0:
            return remove_dir(path)
    return remove_file(path)

--| Returns the info of the file at `path` without following a link. For a symbolic link it is the info of the link
--| itself, whose `kind` is `.sym_link` (POSIX `lstat`). For another file it is what `file_info` returns. On Windows a
--| junction and any other reparse point is `.sym_link` too.
fn link_info(path str) -> Error!FileInfo:
    #if meta.system() == .windows:
        return windows.pathInfo(path, false)
    #else meta.system() == .linux:
        cpath := str.initz(path)
        return linux.file_info(cpath.ptr, lc.linux.AT_SYMLINK_NOFOLLOW)
    #else meta.system() == .macos:
        cpath := str.initz(path)
        cstat := lc.Stat{}
        if lc.lstat(cpath.ptr, &cstat) != 0:
            return last_error()
        return file_info(&cstat)
    #else:
        panic('`link_info` is not supported on this platform.')

--| Returns the target of the symbolic link at `path`, as it was written. A relative target is relative to the
--| directory of the link. A path that is not a link is `error.InvalidArgument`. On Windows the target of a junction
--| is returned too.
fn read_link(path str) -> Error!str:
    #if meta.system() == .windows:
        return windows.readLink(path)
    #else:
        cpath := str.initz(path)
        -- The length of the target is not known beforehand. A target that fills the buffer may have been cut.
        var size int = 256
        while:
            buf := []byte(size, 0)
            n := lc.readlink(cpath.ptr, buf.ptr, lc.size_t(size))
            if n < 0:
                return last_error()
            if int(n) < size:
                return str(buf[0..int(n)])
            size *= 2

--| Makes `path` a symbolic link to `target`, as `ln -s target path` does. The target need not exist. A relative
--| target is relative to the directory of the link, not to the current directory.
--| Something at `path` is `error.AlreadyExists`, and an empty target is `error.InvalidArgument`.
--| On Windows, a target that is a directory when the link is made gives a link to a directory. Making a link there
--| needs Developer Mode or the privilege to make links, and is `error.PermissionDenied` without either.
fn symlink(target str, path str) -> Error!void:
    if target.len() == 0:
        return error.InvalidArgument
    #if meta.system() == .windows:
        var seen str = target
        if !is_absolute_target(target):
            seen = (parent_dir(path) ?else '.') + path_sep + target
        return windows.symlink(target, path, is_dir(seen))
    #else:
        ctarget, cpath := str.initz(target), str.initz(path)
        if lc.symlink(ctarget.ptr, cpath.ptr) != 0:
            return last_error()

-- Whether a link target does not depend on the directory of the link: `/x`, `\x`, `C:\x` or `C:x`.
-fn is_absolute_target(target str) -> bool:
    if target.len() > 0 and is_sep(target[0]):
        return true
    return target.len() >= 2 and target[1] == ':'

--| Sets the permission bits of the file at `path` to `mode` (`0o644`, `0o755`), like `chmod`. A link is followed.
--| `FileInfo.mode` gives the bits back.
--| Windows keeps only whether a file is read-only. A `mode` without the owner write bit (`0o200`) makes the file
--| read-only, and a `mode` with it makes the file writable, as Go does.
fn set_file_mode(path str, mode int) -> Error!void:
    if mode < 0 or mode > 0o7777:
        return error.InvalidArgument
    #if meta.system() == .windows:
        return windows.setMode(path, mode)
    #else:
        cpath := str.initz(path)
        if lc.chmod(cpath.ptr, lc.mode_t(mode)) != 0:
            return last_error()

--| Removes the file at `path`.
fn remove_file(path str) -> Error!void:
    #if meta.system() == .windows:
        path16 := windows.pathToUtf16Le(path)!
        if kernel32.DeleteFileW(path16.ptr) == windows.FALSE:
            -- A read-only file, which POSIX removes when its directory can be written.
            code := kernel32.GetLastError()
            attrs := windows.clearReadOnly(path16, code) ?else return windows.from_win32_error(int(code))
            if kernel32.DeleteFileW(path16.ptr) == windows.FALSE:
                err := windows.fromWin32Error()
                _ = kernel32.SetFileAttributesW(path16.ptr, attrs)
                return err
    #else:
        cpath := str.initz(path)
        if lc.unlink(cpath.ptr) != 0:
            return last_error()

--| Renames or moves the file or directory at `src_path` to `dst_path`. A file at `dst_path` is replaced. An empty
--| directory there is replaced too when `src_path` is a directory, but not on Windows. `rename_new` does not replace.
--| Across file systems it returns `error.CrossesDevices`. In that case, copy it and then remove the original.
fn rename(src_path str, dst_path str) -> Error!void:
    #if meta.system() == .windows:
        src16 := windows.pathToUtf16Le(src_path)!
        dst16 := windows.pathToUtf16Le(dst_path)!
        if kernel32.MoveFileExW(src16.ptr, dst16.ptr, kernel32.MOVEFILE_REPLACE_EXISTING) == windows.FALSE:
            return windows.fromWin32Error()
    #else:
        csrc := str.initz(src_path)
        cdst := str.initz(dst_path)
        if lc.rename(csrc.ptr, cdst.ptr) != 0:
            return last_error()

--| Renames or moves the file or directory at `src_path` to `dst_path`, like `rename`, but never replaces. When
--| something is at `dst_path`, it returns `error.AlreadyExists` and changes nothing. The check and the rename are one
--| step, so another process cannot put a file there in between.
--| A name that the file system takes for the same (`A.txt` for `a.txt` on macOS and Windows) counts as there. When it
--| is the file itself, macOS and Windows rename it, so a change of case works, and Linux returns `error.AlreadyExists`.
--| A file system that cannot rename this way gives `error.InvalidArgument` on Linux (some network file systems) and
--| `error.Unsupported` on macOS.
fn rename_new(src_path str, dst_path str) -> Error!void:
    #if meta.system() == .windows:
        src16 := windows.pathToUtf16Le(src_path)!
        dst16 := windows.pathToUtf16Le(dst_path)!
        -- Without `MOVEFILE_REPLACE_EXISTING` it fails when the destination is there.
        if kernel32.MoveFileExW(src16.ptr, dst16.ptr, kernel32.DWORD(0)) == windows.FALSE:
            return windows.fromWin32Error()
    #else meta.system() == .macos:
        csrc := str.initz(src_path)
        cdst := str.initz(dst_path)
        if lc.macos.renamex_np(csrc.ptr, cdst.ptr, lc.macos.RENAME_EXCL) != 0:
            return last_error()
    #else meta.system() == .linux:
        csrc := str.initz(src_path)
        cdst := str.initz(dst_path)
        if lc.linux.renameat2(lc.AT_FDCWD, csrc.ptr, lc.AT_FDCWD, cdst.ptr, lc.linux.RENAME_NOREPLACE) != 0:
            return last_error()
    #else:
        panic('`rename_new` is not supported on this platform.')

--| Returns the current executable's path. It panics on platforms other than macOS and Windows.
fn resolve_exe_path() -> Error!str:
    #if meta.system() == .windows:
        return windows.getExePathWindows()
    #else meta.system() == .macos:
        buf := [lc.PATH_MAX]byte(0)
        len := i32(buf.len())
        if lc.macos._NSGetExecutablePath(*buf[0], *len) != 0:
            return last_error()
        path := c.from_strz(*buf[0])
        return resolve_path(path)
    #else:
        panic('`resolve_exe_path` is not supported on this platform.')

--| Returns the absolute path of the given path.
fn resolve_path(path str) -> Error!str:
    #if meta.system() == .windows:
        path16 := windows.utf8ToUtf16Le(path)!
        -- First call to get required buffer size
        size := kernel32.GetFullPathNameW(path16.ptr, 0, none, none)
        if size == 0:
            return windows.fromWin32Error()
        -- Allocate buffer and get full path
        buf := []windows.WCHAR(size, 0)
        result := kernel32.GetFullPathNameW(path16.ptr, size, buf.ptr, none)
        if result == 0:
            return windows.fromWin32Error()
        return windows.utf16LeToUtf8(buf)

    #else:
        buf := [lc.PATH_MAX]byte(0)
        pathz := str.initz(path)
        fd := lc.open(pathz.ptr, lc.O_RDONLY || lc.O_CLOEXEC || lc.O_NONBLOCK, lc.mode_t(0))
        if fd == -1:
            return last_error()

        #if meta.system() == .macos:
            file := File{fd: fd}
            if lc.fcntl(file.fd, lc.macos.F_GETPATH, *buf[0]) != 0:
                return last_error()
            return c.from_strz(*buf[0])
        #else meta.system() == .linux:
            -- Closed when it goes away, as on macOS.
            file := File{fd: fd}
            proc_path := str.initz('/proc/self/fd/%{file.fd}')
            len := lc.readlink(proc_path.ptr, *buf[0], lc.PATH_MAX)
            if len < 0:
                return last_error()
            return str(buf[0..len])
        #else:
            panic('`resolve_path` is not supported on this platform.')

--| Sets an environment variable by key.
fn set_env(key str, val str) -> Error!void:
    #if meta.system() == .windows:
        key16 := windows.utf8ToUtf16Le(key)!
        val16 := windows.utf8ToUtf16Le(val)!
        if kernel32.SetEnvironmentVariableW(key16.ptr, val16.ptr) == windows.FALSE:
            return windows.fromWin32Error()

    #else:
        ckey := str.initz(key)
        cval := str.initz(val)
        if lc.setenv(ckey.ptr, cval.ptr, 1) != 0:
            return last_error()

--| Pauses the current thread for `nsecs` nanoseconds.
fn sleep(nsecs int) -> Error!void:
    #if meta.system() == .windows:
        -- Windows Sleep takes milliseconds
        ms := nsecs / 1000000
        if ms == 0 and nsecs > 0:
            ms = 1  -- Minimum 1ms for non-zero sleep
        kernel32.Sleep(kernel32.DWORD(ms))

    #else:
        s := nsecs / ns_per_s
        ns := nsecs % ns_per_s
        req := lc.timespec{
            sec: s,
            nsec: as ns,
        }
        rem := lc.timespec{}
        if lc.nanosleep(*req, *rem) != 0:
            return last_error()

--| Sets the last modification time of the file or directory at `path`. The time is in seconds and nanoseconds since
--| the UNIX epoch, as in `FileInfo` (`mtime_sec`, `mtime_nsec`). The access time stays. A link is followed. On
--| Windows a time before 1601 is `error.InvalidArgument`, and the time is kept to 100 ns.
fn set_file_mtime(path str, sec int, nsec int) -> Error!void:
    if nsec < 0 or nsec >= ns_per_s:
        return error.InvalidArgument
    #if meta.system() == .windows:
        path16 := windows.pathToUtf16Le(path)!
        share := win32.FILE_SHARE_READ || win32.FILE_SHARE_WRITE || win32.FILE_SHARE_DELETE
        -- `FILE_FLAG_BACKUP_SEMANTICS` opens a directory too.
        handle := kernel32.CreateFileW(path16.ptr, kernel32.FILE_WRITE_ATTRIBUTES, share, none, win32.OPEN_EXISTING,
            win32.FILE_FLAG_BACKUP_SEMANTICS, none)
        if as[int] handle == -1:
            return windows.fromWin32Error()
        -- 100 ns intervals since 1601, which must fit 63 bits.
        if sec < -11644473600 or sec > 900000000000:
            return error.InvalidArgument
        intervals := sec * 10000000 + nsec / 100 + 116444736000000000
        ft := win32.FILETIME{dwLowDateTime: win32.DWORD(intervals && 0xffffffff), dwHighDateTime: win32.DWORD(intervals >> 32)}
        ok := kernel32.SetFileTime(handle, none, none, &ft)
        if ok == win32.FALSE:
            err := windows.fromWin32Error()
            _ = kernel32.CloseHandle(handle)
            return err
        _ = kernel32.CloseHandle(handle)
    #else:
        cpath := str.initz(path)
        times := [2]lc.timespec{
            -- `nsec` is a C `long`, which wasm32 keeps in 32 bits.
            lc.timespec{sec: 0, nsec: isize(lc.UTIME_OMIT)},
            lc.timespec{sec: sec, nsec: isize(nsec)},
        }
        if lc.utimensat(lc.AT_FDCWD, cpath.ptr, *times[0], 0) != 0:
            return last_error()

--| Removes an environment variable by key.
fn unset_env(key str) -> Error!void:
    #if meta.system() == .windows:
        key16 := windows.utf8ToUtf16Le(key)!
        -- Setting value to none removes the variable
        _ = kernel32.SetEnvironmentVariableW(key16.ptr, none)
        -- Ignore errors - variable may not exist
    
    #else:
        ckey := str.initz(key)
        if lc.unsetenv(ckey.ptr) != 0:
            return last_error()

--| The error of `parse_env` and `load_env_file`: the text is not a valid `.env` file.
type EnvError error:
    case Syntax

--| The errors of `load_env_file`: those of reading the file and setting a variable, and `Syntax`.
type LoadEnvError = Error || Utf8Error || EnvError

--| Where and why `parse_env` or `load_env_file` failed.
type EnvDiag:
    msg  str = ''
    --| The line, from 1, where the error is.
    line int = 0

--| How `load_env_file` sets the variables.
type EnvFileOptions:
    --| Replaces a variable that is already set. Off, as with Node's `--env-file` and python-dotenv, the environment
    --| wins over the file.
    override bool = false

--| Returns the variables of the `.env` text `text`, as Node's `util.parseEnv` and python-dotenv's `dotenv_values` do.
--| A `#` without a space before it is part of the value (`URL=http://h/#top`), as in python-dotenv; Node cuts there.
--| - One `NAME=value` a line. Spaces around the name, the `=` and the value are dropped, and `export ` in front is
--|   allowed. A name is letters, digits, `_`, `.` and `-`, and does not start with a digit, `.` or `-`.
--| - A blank line and a line that starts with `#` are skipped. After a value without quotes, a `#` with a space or
--|   a tab before it starts a comment, so `A= # note` is `''`.
--| - A value in `'...'` or `` `...` `` is taken as it is. One in `"..."` has the escapes `\n`, `\r`, `\t`, `\\` and
--|   `\"`; another `\` stays. A quoted value can span lines, and a `#` comment may follow it.
--| - `${NAME}` is not expanded. A name that comes again replaces the earlier value.
--| Anything else, such as a line without `=`, a quote that does not end or a NUL byte in a value, is `error.Syntax`.
fn parse_env(text str) -> EnvError!Map[str, str]:
    var diag EnvDiag = {}
    return parse_env(text, &&diag)

--| Returns the variables of the `.env` text `text`. On failure, `diag` tells where and why.
fn parse_env(text str, diag &&EnvDiag) -> EnvError!Map[str, str]:
    diag.* = {}
    var vars Map[str, str] = {}
    n := text.len()
    i := if (text.starts_with('\xef\xbb\xbf')) 3 else 0
    line := 1
    while i < n:
        i = env_skip_blank(text, i)
        if i >= n:
            break
        b := text[i]
        if b == '\n' or b == '\r':
            i = env_line_end(text, i)
            line += 1
            continue
        if b == '#':
            i = env_line_end(text, i + (text[i..].index_newline() ?else n - i))
            line += 1
            continue
        if text[i..].starts_with('export ') or text[i..].starts_with('export\t'):
            i = env_skip_blank(text, i + 7)
        start := i
        if i < n and (text[i] == '_' or (text[i] >= 'a' and text[i] <= 'z') or (text[i] >= 'A' and text[i] <= 'Z')):
            while i < n and env_name_byte(text[i]):
                i += 1
        name := text[start..i]
        if name.len() == 0:
            diag.line = line
            diag.msg = 'Expected a variable name on line %{line}.'
            return error.Syntax
        i = env_skip_blank(text, i)
        if i >= n or text[i] != '=':
            diag.line = line
            -- The name is left out: a line without `=` may be a secret pasted alone.
            diag.msg = 'Expected `=` after the name on line %{line}.'
            return error.Syntax
        i = env_skip_blank(text, i + 1)
        var value str = ''
        if i < n and (text[i] == '"' or text[i] == '\'' or text[i] == '`'):
            quote := text[i]
            start_line := line
            i += 1
            -- The parts of the value between its escapes and `\r\n` breaks, joined at the end.
            var parts []str = {}
            seg := i
            while:
                if i >= n:
                    diag.line = start_line
                    diag.msg = 'The quoted value of %{env_name_text(name)} that starts on line %{start_line} does not end.'
                    return error.Syntax
                c := text[i]
                if c == quote:
                    parts += text[seg..i]
                    i += 1
                    break
                if c == '\\' and quote == '"' and i + 1 < n:
                    esc := env_escape(text[i + 1])
                    if esc.len() > 0:
                        parts += text[seg..i]
                        parts += esc
                        i += 2
                        seg = i
                        continue
                if c == '\r' and i + 1 < n and text[i + 1] == '\n':
                    -- A file saved with `\r\n` gives `\n` in the value.
                    parts += text[seg..i]
                    i += 1
                    seg = i
                    continue
                if c == '\n' or c == '\r':
                    line += 1
                i += 1
            value = if (parts.len() == 1) parts[0] else parts.join('')
            i = env_skip_blank(text, i)
            if i < n and text[i] == '#':
                i += text[i..].index_newline() ?else n - i
            else i < n and text[i] != '\n' and text[i] != '\r':
                diag.line = line
                diag.msg = 'Expected the end of the line after the quoted value of %{env_name_text(name)} on line %{line}.'
                return error.Syntax
        else:
            end := i + (text[i..].index_newline() ?else n - i)
            cut := end
            for i..end |j|:
                -- `text[j - 1]` is at least the `=`. A value that is only ` # ...` is empty.
                if text[j] == '#' and (text[j - 1] == ' ' or text[j - 1] == '\t'):
                    cut = j
                    break
            value = text[i..cut].trim({' ', '\t'})
            i = end
        if value.index(byte(0)) != none:
            diag.line = line
            diag.msg = 'The value of %{env_name_text(name)} on line %{line} has a NUL byte, which no environment variable can hold.'
            return error.Syntax
        vars[name] = value
        if i < n:
            i = env_line_end(text, i)
            line += 1
    return vars

-- The name for a message: `NAME` in backticks, or `a variable` when it is longer than 64 bytes and may be a secret.
-fn env_name_text(name str) -> str:
    if name.len() > 64:
        return 'a variable'
    return '`%{name}`'

-fn env_skip_blank(text str, i int) -> int:
    j := i
    while j < text.len() and (text[j] == ' ' or text[j] == '\t'):
        j += 1
    return j

-- The index after the line break at `i` (`\n`, `\r\n` or `\r`).
-fn env_line_end(text str, i int) -> int:
    if i < text.len() and text[i] == '\r' and i + 1 < text.len() and text[i + 1] == '\n':
        return i + 2
    return i + 1

-fn env_name_byte(b byte) -> bool:
    return (b >= 'a' and b <= 'z') or (b >= 'A' and b <= 'Z') or (b >= '0' and b <= '9') or b == '_' or b == '.' or b == '-'

-- The text of the escape `\b` in a `"..."` value, or `''` when `b` does not make one.
-fn env_escape(b byte) -> str:
    switch b:
        case 'n': return '\n'
        case 'r': return '\r'
        case 't': return '\t'
        case '\\': return '\\'
        case '"': return '"'
        else: return ''

--| Reads the `.env` file at `path` and sets its variables in the environment of this process, as Node's
--| `process.loadEnvFile` and python-dotenv's `load_dotenv` do. A variable that is already set keeps its value. The
--| syntax is that of `parse_env`. Nothing is set when the file has a syntax error. When `set_env` fails (a value over
--| 32767 characters on Windows), the variables before it in no set order stay set.
fn load_env_file(path str) -> LoadEnvError!void:
    var diag EnvDiag = {}
    return load_env_file(path, {}, &&diag)

--| Reads the `.env` file at `path` and sets its variables, with `opts` (`{override: true}` replaces set variables).
fn load_env_file(path str, opts EnvFileOptions) -> LoadEnvError!void:
    var diag EnvDiag = {}
    return load_env_file(path, opts, &&diag)

--| Reads the `.env` file at `path` and sets its variables. On a syntax error, `diag` tells where and why.
fn load_env_file(path str, opts EnvFileOptions, diag &&EnvDiag) -> LoadEnvError!void:
    diag.* = {}
    text := read_file(path)!
    vars := parse_env(text, diag)!
    for vars |entry|:
        if !opts.override and get_env(entry.key) != none:
            continue
        set_env(entry.key, entry.value)!

--| Adds the text `contents` at the end of the file at `path`, which is created if it is missing. Add bytes with
--| `append_file_bytes`.
fn append_file(path str, contents str) -> Error!void:
    file := open_file(path, .append)!
    file.write_all(contents)!

--| Adds the bytes `contents` at the end of the file at `path`, which is created if it is missing.
fn append_file_bytes(path str, contents []byte) -> Error!void:
    file := open_file(path, .append)!
    file.write_all(contents)!

--| Writes the text `contents` to a file. Write bytes with `write_file_bytes`.
fn write_file(path str, contents str) -> Error!void:
    file := create_file(path)!
    file.write_all(contents)!

--| Writes the bytes `contents` to a file.
fn write_file_bytes(path str, contents []byte) -> Error!void:
    file := create_file(path)!
    file.write_all(contents)!

type ArgOption:
    name  str
    value str

type ArgsResult:
    opts []ArgOption

    -- The arguments that are not options.
    rest []str

fn (&ArgsResult) at(name str) -> str:
    return self.get(name) ?else panic("Missing option `%{name}`.")

fn (&ArgsResult) contains(name str) -> bool:
    return self.get(name) != none

fn (&ArgsResult) get(name str) -> ?str:
    for self.opts |opt|:
        if opt.name == name:
            return opt.value
    return none

fn (&ArgsResult) get_all(name str) -> []str:
    res := []str{}
    for self.opts |opt|:
        if opt.name == name:
            res += opt.value
    return res
    
type File:
    with io.Reader
    with io.Writer
    with NoCopy
    fd     FileHandle
    -- Private, because `close` also drops the cleanup of `guard`. Setting the field from outside would leave the
    -- cleanup to close a handle number that may belong to another file by then.
    -closed bool = false
    -- The id of the cleanup that closes `fd` when the value is swept without `@deinit` (a panic, an interrupt or
    -- the end of the VM). 0 for none: the standard streams and a handle that the caller gave.
    -guard int = 0
    -- 1, 2 or 3 for stdin, stdout and stderr (`os.stdin()`): `close` leaves them open, and the reads of stdin go
    -- through the buffer of `read_line`.
    -std int = 0

fn (&File) @deinit():
    self.close()

--| Sends the file to another thread (`spawn`) as a new handle to the same open file, which the other thread closes.
--| `spawn work(move file)` closes the handle of this thread. Both handles share the position in the file.
fn (&File) @send(dst Thread) -> File:
    -- The standard streams belong to the process, and a closed file has no handle.
    if self.std != 0 or self.closed:
        return File{fd: self.fd, closed: self.closed, std: self.std}
    fd := dup_handle(self.fd) !else |err|:
        panic('Cannot send the file to another thread: %{err}.')
    return File{fd: fd, guard: _fd_guard_for(dst, as[int] fd)}

-- Returns a new handle to the open file of `fd`. The programs that this process starts do not inherit it.
-fn dup_handle(fd FileHandle) -> Error!FileHandle:
    #if meta.system() == .windows:
        process := kernel32.GetCurrentProcess()
        res := fd
        if kernel32.DuplicateHandle(process, fd, process, *res, 0, windows.FALSE, kernel32.DUPLICATE_SAME_ACCESS) == windows.FALSE:
            return windows.fromWin32Error()
        return res
    #else meta.system() == .macos or meta.system() == .linux:
        #if meta.system() == .macos:
            res := lc.fcntl(fd, lc.macos.F_DUPFD_CLOEXEC, lc.c_int(0))
        #else:
            res := lc.fcntl(fd, lc.linux.F_DUPFD_CLOEXEC, lc.c_int(0))
        if res == -1:
            return last_error()
        return res
    #else:
        panic('`File.@send` is not supported on this platform.')

--| Whether `close` was called.
fn (&File) is_closed() -> bool:
    return self.closed

--| Closes the file handle. Do not use the file afterwards: the OS can give its handle to another file.
fn (&File) close() -> void:
    if self.closed:
        return
    if self.std != 0:
        self.closed = true
        return
    if self.guard != 0:
        _fd_unguard(self.guard)
        self.guard = 0

    #if meta.system() == .windows:
        if kernel32.CloseHandle(self.fd) == windows.FALSE:
            panic("Unexpected system error: %{windows.fromWin32Error()}.")
    #else:
        if lc.close(self.fd) != 0:
            panic("Unexpected system error: %{last_error()}.")

    self.closed = true

--| Returns info about the file.
fn (&File) info() -> Error!FileInfo:
    #if meta.system() == .linux:
        return linux.file_info(self.fd)
    #else meta.system() == .macos:
        cstat := lc.Stat{}
        if lc.fstat(self.fd, &cstat) != 0:
            return last_error()
        return file_info(&cstat)
    #else meta.system() == .windows:
        info := kernel32.BY_HANDLE_FILE_INFORMATION{
            dwFileAttributes: undef, ftCreationTime: undef,
            ftLastAccessTime: undef, ftLastWriteTime: undef,
            dwVolumeSerialNumber: undef, nFileSizeHigh: undef,
            nFileSizeLow: undef, nNumberOfLinks: undef,
            nFileIndexHigh: undef, nFileIndexLow: undef,
        }
        if kernel32.GetFileInformationByHandle(self.fd, &info) == windows.FALSE:
            return windows.fromWin32Error()
        return windows.fileInfoFromHandle(&info)
    #else:
        panic('`File.info` is not supported on this platform.')

--| Reads into `buf` and returns the number of bytes read, or 0 at the end of the file. Implements `io.Reader`: the
--| open `!int` that `io.Reader.read` returns accepts `os.Error!int`.
#[runs_script]
fn (&File) read(buf [&]byte) -> Error!int:
    return self.read_span(buf)

#[runs_script]
-fn (&File) read_span(buf [&]byte) -> Error!int:
    if self.std == 1:
        -- Reads through the buffer of `read_line`, which holds what `read_line` read past its line.
        if buf.length == 0:
            return 0
        raw := stdin_op(3, buf.length)
        if raw.fail != 0:
            return os_error(raw.fail)
        for 0..raw.out.len() |i|:
            buf[i] = raw.out[i]
        return raw.out.len()
    return self.read_plain(buf)

-- A read of a file that is not stdin, which does not suspend a fiber.
-fn (&File) read_plain(buf [&]byte) -> Error!int:
    #if meta.system() == .windows:
        var bytes_read windows.DWORD = 0
        result := kernel32.ReadFile(self.fd, as buf.base, windows.DWORD(buf.length), &bytes_read, none)
        if result == windows.FALSE:
            return windows.fromWin32Error()
        return as[int] bytes_read
    #else:
        read := lc.read(self.fd, as buf.base, buf.length)
        if read == -1:
            return last_error()
        return read

#[runs_script]
fn (&File) read(bytes int) -> Error![]byte:
    buf := []byte(bytes, 0)
    read := self.read_span(buf.span())!
    buf.size_down(read)
    return buf

--| Reads to the end of the file.
#[runs_script]
fn (&File) read_all() -> Error![]byte:
    res := []byte{}
    buf := [4096]byte(0)
    while:
        read := self.read_fill(buf[..])!
        res += buf[0..read]
        if read < buf.len():
            break
    return res

--| Reads until the buffer `as_buf` is full or the file ends, and returns the number of bytes read. A number less than
--| the length of the buffer means that the end of the file was reached.
#[runs_script]
fn (&File) read_fill(as_buf AsSpan[byte]) -> Error!int:
    buf := as_buf.span()
    i := 0
    while i < buf.len():
        read := self.read_span(buf[i..])!
        if read == 0:
            break
        i += read
    return i

--| Reads the next line and returns it without its line break (`\n` or `\r\n`), or `none` at the end of the file.
--| A file other than stdin is read one byte at a time, so that nothing past the line is consumed. Use `io.Scanner` to
--| read many lines.
#[runs_script]
fn (&File) read_line() -> Error!?str:
    if self.std == 1:
        return read_line()
    var line []byte = {}
    buf := [1]byte(0)
    while:
        n := self.read_span(buf[..])!
        if n == 0:
            if line.len() == 0:
                return none
            break
        if buf[0] == '\n':
            break
        line += buf[0]
    if line.len() > 0 and line[line.len() - 1] == '\r':
        line.size_down(line.len() - 1)
    return str(line)

--| Whether the file is a terminal (a console on Windows), and not a pipe or a file.
fn (&File) is_terminal() -> bool:
    #if meta.system() == .windows:
        return _is_terminal(as[int] self.fd)
    #else:
        return _is_terminal(int(self.fd))

--| Seeks the read/write position by `n` bytes from the current position.
fn (&File) seek(n int) -> Error!void:
    #if meta.system() == .windows:
        windows.seek_file(self.fd, n, windows.core.FILE_CURRENT)!
    #else:
        res := lc.lseek(self.fd, lc.off_t(n), lc.SEEK_CUR)
        if res == -1:
            return last_error()

--| Seeks the read/write position by `n` bytes from the end. On Windows a positive `n` is `error.InvalidArgument`. On
--| the other platforms it moves past the end, and a write there fills the gap with zero bytes.
fn (&File) seek_from_end(n int) -> Error!void:
    #if meta.system() == .windows:
        windows.seek_file_from_end(self.fd, n)!
    #else:
        res := lc.lseek(self.fd, lc.off_t(n), lc.SEEK_END)
        if res == -1:
            return last_error()

--| Seeks the read/write position to `n` bytes from the start. Negative `n` is invalid.
fn (&File) seek_from_start(n int) -> Error!void:
    #if meta.system() == .windows:
        windows.seek_file_from_start(self.fd, n)!
    #else:
        res := lc.lseek(self.fd, lc.off_t(n), lc.SEEK_SET)
        if res == -1:
            return last_error()

--| Writes a string to the current file position.
fn (&File) write(val str) -> Error!int:
    #if meta.system() == .windows:
        var bytes_written windows.DWORD = 0
        result := kernel32.WriteFile(self.fd, as val.ptr, windows.DWORD(val.len()), &bytes_written, none)
        if result == windows.FALSE:
            return windows.fromWin32Error()
        return as[int] bytes_written
        
    #else:
        written := lc.write(self.fd, as val.ptr, val.len())
        if written == -1:
            return last_error()
        return written

--| Writes the span `buf` to the file and returns the number of bytes written. Implements `io.Writer`: the open `!int`
--| that `io.Writer.write` returns accepts `os.Error!int`.
fn (&File) write(buf [&const]byte) -> Error!int:
    return self.write_span(buf)

-fn (&File) write_span(buf [&const]byte) -> Error!int:
    #if meta.system() == .windows:
        var bytes_written windows.DWORD = 0
        result := kernel32.WriteFile(self.fd, as buf.ptr(), windows.DWORD(buf.len()), &bytes_written, none)
        if result == windows.FALSE:
            return windows.fromWin32Error()
        return as[int] bytes_written

    #else:
        written := lc.write(self.fd, as buf.ptr(), buf.len())
        if written == -1:
            return last_error()
        return written

--| Writes `buf` to the file and returns the number of bytes written.
fn (&File) write(buf []byte) -> Error!int:
    #if meta.system() == .windows:
        var bytes_written windows.DWORD = 0
        result := kernel32.WriteFile(self.fd, as buf.ptr, windows.DWORD(buf.len()), &bytes_written, none)
        if result == windows.FALSE:
            return windows.fromWin32Error()
        return as[int] bytes_written

    #else:
        written := lc.write(self.fd, as buf.ptr, buf.len())
        if written == -1:
            return last_error()
        return written

fn (&File) write_all(val str) -> Error!void:
    self.write_all_span(val.span())!

fn (&File) write_all(val [&const]byte) -> Error!void:
    self.write_all_span(val)!

fn (&File) write_all(as_val AsSpan[byte]) -> Error!void:
    self.write_all_span(as_val.span().const_span())!

-fn (&File) write_all_span(val [&const]byte) -> Error!void:
    i := 0
    while i < val.len():
        n := self.write_span(val[i..]) !else |err|:
            -- Nothing was written.
            if err == error.Interrupted:
                continue
            return err
        if n == 0:
            return error.Unknown
        i += n

type Dir:
    with NoCopy
    fd     FileHandle
    -- As for `File`.
    -closed bool = false
    -guard int = 0
    path str = '' -- TODO: Required by AI DirIterator implementation. Replace with NtQueryDirectoryFile.

fn (&Dir) @deinit():
    self.close()

--| Whether `close` was called.
fn (&Dir) is_closed() -> bool:
    return self.closed

fn (&Dir) close():
    if self.closed:
        return
    if self.guard != 0:
        _fd_unguard(self.guard)
        self.guard = 0

    #if meta.system() == .windows:
        -- Windows Dir doesn't use fd directly, iterator handles are closed separately
        pass
    #else:
        res := lc.close(self.fd)
        if res != 0:
            panic("Unexpected system error: %{last_error()}.")

    self.closed = true

--| Returns info about the directory.
fn (&Dir) info() -> Error!FileInfo:
    #if meta.system() == .linux:
        return linux.file_info(self.fd)
    #else meta.system() == .macos:
        cstat := lc.Stat{}
        if lc.fstat(self.fd, &cstat) != 0:
            return last_error()
        return file_info(&cstat)
    #else meta.system() == .windows:
        -- Use path to get directory info
        return file_info(self.path)
    #else:
        panic('`Dir.info` is not supported on this platform.')

--| Returns a new iterator over the directory entries.
fn (&Dir) iterator() -> DirIterator:
    return new_dir_iterator()

-fn new_dir_iterator() -> DirIterator:
    var new DirIterator = undef
    #if meta.system() == .macos:
        new = {impl: macos.DirIteratorImpl()}
    #else meta.system() == .linux:
        new = {impl: linux.DirIteratorImpl()}
    #else meta.system() == .windows:
        -- Initialize with struct literal, find_data will be filled by FindFirstFileW
        -- Note: We don't store dir_path to avoid string reference counting issues
        new = {impl: windows.DirIteratorImpl{find_data: undef}}
    #else:
        panic('`DirIterator` is not supported on this platform.')
    return new

--| Returns a depth-first walker over the entries of the directory and of its subdirectories, for
--| `while w.next()! |e|:`.
--| A directory is yielded before its contents. The order inside one directory is the order of the OS. Symbolic links
--| are yielded with their kind and are not followed.
--| The walker opens its own handle to the directory, so it does not borrow `self`. An error from opening it comes
--| from the first `next`.
fn (&Dir) walk() -> Walker:
    w := Walker{}
    dir := open_walk_root(self) !else |err|:
        w.pending = err
        return w
    w.stack << WalkFrame{dir: dir, iter: new_dir_iterator(), path: ''}
    return w

--| A depth-first walk over a directory tree, from `Dir.walk`. It keeps the directories on the current path
--| open, and closes each one when the walk leaves it or when the walker is destroyed.
type Walker:
    with NoCopy
    -stack Array[WalkFrame] = {}
    -- An error from opening the root, returned by the first `next`.
    -pending ?Error = none
    -- Whether the last `next` gave an entry that `skip` can act on. False after an error, `none` or a `skip`.
    -can_skip bool = false

-type WalkFrame:
    with NoCopy
    dir  Dir
    iter DirIterator
    -- The path of `dir` relative to the walk root, empty for the root.
    path str

-const path_sep str = switch meta.system():
    case .windows => '\\'
    else => '/'

-- Opens a new handle to `dir` for a walk.
-fn open_walk_root(dir &Dir) -> Error!Dir:
    -- The number of a closed handle can belong to another file by now.
    if dir.closed:
        return error.InvalidArgument
    #if meta.system() == .windows:
        return open_dir(dir.path, true)
    #else:
        return open_dir_at(dir.fd, '.')

#[cond=meta.system() != .windows]
-fn open_dir_at(dir_fd FileHandle, name str) -> Error!Dir:
    cname := str.initz(name)
    fd := lc.openat(dir_fd, cname.ptr, lc.O_RDONLY || lc.O_DIRECTORY || lc.O_CLOEXEC, lc.mode_t(0))
    if fd == -1:
        return last_error()
    return {fd: fd, guard: _fd_guard(as[int] fd)}

-fn (&&Walker) top_next() -> Error!?DirEntry:
    top := &self.stack[self.stack.len() - 1]
    return top.iter.next(&top.dir)

-fn (&&Walker) top_path() -> str:
    top := &self.stack[self.stack.len() - 1]
    return top.path

-- Opens the subdirectory `name` of the directory on top of the stack.
-fn (&&Walker) top_open(name str) -> Error!Dir:
    top := &self.stack[self.stack.len() - 1]
    #if meta.system() == .windows:
        return open_dir(top.dir.path + path_sep + name, true)
    #else:
        return open_dir_at(top.dir.fd, name)

--| Returns the next entry, or `none` when the walk is done. An error from reading a directory closes that
--| directory, and the next call goes on with the rest of its parent. An error from opening a subdirectory
--| skips it: its entry is not returned, and the next call goes on after it.
fn (&&Walker) next() -> Error!?WalkEntry:
    self.can_skip = false
    if self.pending |err|:
        self.pending = none
        return err
    while self.stack.len() > 0:
        entry := self.top_next() !else |err|:
            self.stack.remove(self.stack.len() - 1)
            return err
        if entry |e|:
            parent := self.top_path()
            var path str = e.name
            if parent.len() > 0:
                path = parent + path_sep + e.name
            if e.kind == .directory:
                sub := self.top_open(e.name)!
                self.stack << WalkFrame{dir: sub, iter: new_dir_iterator(), path: path}
            self.can_skip = true
            return WalkEntry{path: path, name: e.name, kind: e.kind}
        self.stack.remove(self.stack.len() - 1)
    return none

--| Skips what is left of the walk below the last entry. When `next` gave a directory, that is its contents. Otherwise
--| it is the rest of the directory that holds the entry, as with walkdir's `skip_current_dir` (Go: `fs.SkipDir`). The
--| directory is closed at once.
--| `skip` acts on the entry that the last `next` gave. It does nothing before the first entry, after an error, after
--| `none` and when it is called a second time in a row.
fn (&&Walker) skip():
    if self.can_skip and self.stack.len() > 0:
        self.stack.remove(self.stack.len() - 1)
    self.can_skip = false

--| An entry of `Walker.next`.
type WalkEntry:
    --| The path relative to the walk root, joined with the separator of the OS (`/`, `\` on Windows).
    path str
    --| The base name.
    name str
    kind FileKind

type DirIterator:
    impl DirIteratorImpl

--| Returns the next directory entry.
fn (&DirIterator) next(dir &Dir) -> Error!?DirEntry:
    return self.impl.next(dir)

type DirIteratorStub

fn (&DirIteratorStub) next(dir &Dir) -> Error!?DirEntry:
    panic('`DirIterator` is not supported on this platform.')

type DirIteratorImpl = switch meta.system():
    case .macos => macos.DirIteratorImpl
    case .linux => linux.DirIteratorImpl
    case .windows => windows.DirIteratorImpl
    else => DirIteratorStub

--| An entry of a directory, from `read_dir` and `Dir.iterator`.
type DirEntry:
    --| The kind that the directory reports. A link is `.sym_link`. On Linux some file systems do not report it (some
    --| network and overlay file systems). The kind is then `.unknown`, and `file_info` tells it.
    kind FileKind
    --| The base name.
    name str

type FileInfo:
    --| The number of the file on its device. Hard links to one file share it. With `device` it tells one file from
    --| another. On Windows it is 0 when the file could not be opened to ask.
    inode int
    --| The device (Windows: the volume serial number) that holds the file. An `inode` is unique only on one device.
    device int
    size  int
    mode  i32
    kind  FileKind

    -- Last access time since UNIX epoch.
    atime_sec  int
    atime_nsec int

    -- Last modification time since UNIX epoch.
    mtime_sec  int
    mtime_nsec int

    -- Last status/metadata change time since UNIX epoch. 
    ctime_sec  int
    ctime_nsec int

type FileKind enum:
    case block_device
    case character_device
    case directory
    case named_pipe
    case sym_link
    case file
    case unix_domain_socket
    case whiteout
    case door
    case event_port
    case unknown

type OpenMode enum:
    case read
    --| Writes from the start, over what is there.
    case write
    case read_write
    --| Creates the file if it is missing, and puts each write at the end of the file, even when another process
    --| writes to it (`O_APPEND`). The file cannot be read through it.
    case append
