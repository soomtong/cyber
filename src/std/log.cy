--| Leveled and structured logs, like Go's `log/slog`, Python's `logging` and Rust's `log`. A line has a level, a
--| message and key-value fields, and goes to stderr by default:
--| ```cy
--| use log
--|
--| log.info('served', 'path', '/users', 'ms', 12)
--| --> 2027-01-02T08:06:50.378Z INFO  served path=/users ms=12
--| ```
--| Keys are strings and values are of any type. A call takes up to six pairs; an odd number of arguments after the
--| message is a compile error. `setup` picks the level, the format (text or JSON Lines) and where the lines go. The
--| settings belong to the process: every thread and fiber writes with them, and lines do not mix. `use log` hides the
--| builtin `log(x)` of the file, which sends a value to the host.

use json
use meta

--| How important a line is. A line below the level of `setup` is dropped.
type Level enum:
    case debug
    case info
    case warn
    case error

--| The format of a line.
type Format enum:
    --| `2027-01-02T08:06:50.378Z INFO  served path=/users ms=12`, for people. The level has a color when the stream
    --| shows colors, as `term.color_enabled` decides. Programs read the `json` format: the message is not quoted, so
    --| a message with `k=v` in it looks like a field.
    case text
    --| One JSON object a line (JSON Lines): `{"time":"2027-01-02T08:06:50.378Z","level":"info","msg":"served",
    --| "path":"/users","ms":12}`, for programs.
    case json

--| The standard stream that the lines go to when no `file` is set.
type Out enum:
    case stderr
    case stdout

--| An error from opening the `file` of `setup`.
type Error error:
    case NotFound
    case PermissionDenied
    case IsADirectory
    case NotADirectory
    case NoSpace
    case ReadOnly
    case NameTooLong
    case TooManyOpenFiles
    case InvalidArgument
    --| Files are not supported (WebAssembly).
    case Unsupported
    case Unknown

--| The settings of `setup`.
type Options:
    --| The least level that is written.
    level Level = .info
    format Format = .text
    --| Whether a line starts with the time, in UTC with milliseconds (RFC 3339). Turn it off when the lines go to a
    --| place that adds the time, such as journald.
    time bool = true
    out Out = .stderr
    --| A file that the lines are added to, instead of `out`. It is created with mode 0644 when it does not exist.
    --| There is no rotation: after logrotate moves the file, call `setup` again.
    file ?str = none

--| Sets how the lines are written, for the whole process, all at once: a setting that `opts` leaves out goes back
--| to its default, so `setup({format: .json})` after `set_level(.debug)` writes from `.info` again. The default is
--| `Options{}`: `.info`, text with the time, stderr. On an error from opening `file`, the settings stay as they were.
--| ```cy
--| level := log.parse_level(os.get_env('LOG_LEVEL') ?else 'info') ?else log.Level.info
--| log.setup({level: level, format: .json})!
--| ```
fn setup(opts Options) -> Error!void:
    var out int = int(opts.out)
    var path str = ''
    if opts.file |f|:
        out = 2
        path = f
    code := _setup(int(opts.level), int(opts.format), opts.time, out, path)
    if code != 0:
        return open_error(code)

--| Sets the least level that is written, and keeps the other settings.
fn set_level(level Level):
    _set_level(int(level))

--| The least level that is written.
fn level() -> Level:
    return level_of(_snapshot() && 3)

--| The format of the lines.
fn format() -> Format:
    return if ((_snapshot() && 4) != 0) Format.json else Format.text

--| Whether a line at `level` is written. Values are turned into text only for a line that is written, but the
--| arguments of a call are computed before it; put a costly value behind `if log.enabled(.debug):`.
fn enabled(level Level) -> bool:
    return int(level) >= (_snapshot() && 3)

--| Reads a level by its name, in any case: `debug`, `info`, `warn` (or `warning`) and `error`. Returns `none` for
--| another text.
fn parse_level(name str) -> ?Level:
    switch name.trim({' ', '\t', '\r', '\n'}).lower():
        case 'debug': return .debug
        case 'info': return .info
        case 'warn', 'warning': return .warn
        case 'error': return .error
        else: return none

--| A logger with fields that every line of it has, such as the id of a request. Make one with `log.with`.
--| ```cy
--| req := log.with('request_id', id)
--| req.info('served', 'ms', 12)
--| --> 2027-01-02T08:06:50.378Z INFO  served request_id=7f3a ms=12
--| ```
type Logger:
    -fields []Field = {}

-- A field rendered for both formats: ` key=value` and `,"key":value`.
-type Field:
    text str
    json str

--| Writes a line at `level`, which a program can choose at run time (`log.at(if (ok) .info else .warn, ...)`).
fn at(level Level, msg str):
    emit({}, level, msg)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1):
    emit({}, level, msg, k1, v1)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit({}, level, msg, k1, v1, k2, v2)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit({}, level, msg, k1, v1, k2, v2, k3, v3)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit({}, level, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit({}, level, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes a line at `level` with fields. See `at(level, msg)`.
fn at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit({}, level, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.debug`: details to find a fault, off by default.
fn debug(msg str):
    emit({}, .debug, msg)

--| Writes `msg` at `.debug` with 1 field.
fn debug(msg str, k1 str, v1 %V1):
    emit({}, .debug, msg, k1, v1)

--| Writes `msg` at `.debug` with 2 fields.
fn debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit({}, .debug, msg, k1, v1, k2, v2)

--| Writes `msg` at `.debug` with 3 fields.
fn debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit({}, .debug, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.debug` with 4 fields.
fn debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit({}, .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.debug` with 5 fields.
fn debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit({}, .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.debug` with 6 fields.
fn debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit({}, .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.info`: what the program does.
fn info(msg str):
    emit({}, .info, msg)

--| Writes `msg` at `.info` with 1 field.
fn info(msg str, k1 str, v1 %V1):
    emit({}, .info, msg, k1, v1)

--| Writes `msg` at `.info` with 2 fields.
fn info(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit({}, .info, msg, k1, v1, k2, v2)

--| Writes `msg` at `.info` with 3 fields.
fn info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit({}, .info, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.info` with 4 fields.
fn info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit({}, .info, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.info` with 5 fields.
fn info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit({}, .info, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.info` with 6 fields.
fn info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit({}, .info, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.warn`: something is wrong, and the program goes on.
fn warn(msg str):
    emit({}, .warn, msg)

--| Writes `msg` at `.warn` with 1 field.
fn warn(msg str, k1 str, v1 %V1):
    emit({}, .warn, msg, k1, v1)

--| Writes `msg` at `.warn` with 2 fields.
fn warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit({}, .warn, msg, k1, v1, k2, v2)

--| Writes `msg` at `.warn` with 3 fields.
fn warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit({}, .warn, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.warn` with 4 fields.
fn warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit({}, .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.warn` with 5 fields.
fn warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit({}, .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.warn` with 6 fields.
fn warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit({}, .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.error`: an operation failed.
fn error(msg str):
    emit({}, .error, msg)

--| Writes `msg` at `.error` with 1 field.
fn error(msg str, k1 str, v1 %V1):
    emit({}, .error, msg, k1, v1)

--| Writes `msg` at `.error` with 2 fields.
fn error(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit({}, .error, msg, k1, v1, k2, v2)

--| Writes `msg` at `.error` with 3 fields.
fn error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit({}, .error, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.error` with 4 fields.
fn error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit({}, .error, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.error` with 5 fields.
fn error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit({}, .error, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.error` with 6 fields.
fn error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit({}, .error, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Returns a `Logger` whose lines have the field `key` with `value`, rendered now.
fn with(k1 str, v1 %V1) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    return l

--| Returns a `Logger` whose lines have 2 fields.
fn with(k1 str, v1 %V1, k2 str, v2 %V2) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    return l

--| Returns a `Logger` whose lines have 3 fields.
fn with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    return l

--| Returns a `Logger` whose lines have 4 fields.
fn with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    return l

--| Returns a `Logger` whose lines have 5 fields.
fn with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    l.fields.append(field(k5, v5))
    return l

--| Returns a `Logger` whose lines have 6 fields.
fn with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6) -> Logger:
    var l Logger = {}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    l.fields.append(field(k5, v5))
    l.fields.append(field(k6, v6))
    return l

--| Returns a copy of the logger with one more field.
fn (&Logger) with(k1 str, v1 %V1) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    return l

--| Returns a copy of the logger with 2 more fields.
fn (&Logger) with(k1 str, v1 %V1, k2 str, v2 %V2) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    return l

--| Returns a copy of the logger with 3 more fields.
fn (&Logger) with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    return l

--| Returns a copy of the logger with 4 more fields.
fn (&Logger) with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    return l

--| Returns a copy of the logger with 5 more fields.
fn (&Logger) with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    l.fields.append(field(k5, v5))
    return l

--| Returns a copy of the logger with 6 more fields.
fn (&Logger) with(k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6) -> Logger:
    var l Logger = {fields: self.fields}
    l.fields.append(field(k1, v1))
    l.fields.append(field(k2, v2))
    l.fields.append(field(k3, v3))
    l.fields.append(field(k4, v4))
    l.fields.append(field(k5, v5))
    l.fields.append(field(k6, v6))
    return l

--| Writes a line at `level` with the fields of the logger. See `log.at`.
fn (&Logger) at(level Level, msg str):
    emit(self.fields.span(), level, msg)

--| Writes a line at `level` with the fields of the logger and 1 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1):
    emit(self.fields.span(), level, msg, k1, v1)

--| Writes a line at `level` with the fields of the logger and 2 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit(self.fields.span(), level, msg, k1, v1, k2, v2)

--| Writes a line at `level` with the fields of the logger and 3 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit(self.fields.span(), level, msg, k1, v1, k2, v2, k3, v3)

--| Writes a line at `level` with the fields of the logger and 4 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit(self.fields.span(), level, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes a line at `level` with the fields of the logger and 5 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit(self.fields.span(), level, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes a line at `level` with the fields of the logger and 6 more.
fn (&Logger) at(level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit(self.fields.span(), level, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.debug` with the fields of the logger.
fn (&Logger) debug(msg str):
    emit(self.fields.span(), .debug, msg)

--| Writes `msg` at `.debug` with the fields of the logger and 1 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1):
    emit(self.fields.span(), .debug, msg, k1, v1)

--| Writes `msg` at `.debug` with the fields of the logger and 2 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit(self.fields.span(), .debug, msg, k1, v1, k2, v2)

--| Writes `msg` at `.debug` with the fields of the logger and 3 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit(self.fields.span(), .debug, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.debug` with the fields of the logger and 4 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit(self.fields.span(), .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.debug` with the fields of the logger and 5 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit(self.fields.span(), .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.debug` with the fields of the logger and 6 more.
fn (&Logger) debug(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit(self.fields.span(), .debug, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.info` with the fields of the logger.
fn (&Logger) info(msg str):
    emit(self.fields.span(), .info, msg)

--| Writes `msg` at `.info` with the fields of the logger and 1 more.
fn (&Logger) info(msg str, k1 str, v1 %V1):
    emit(self.fields.span(), .info, msg, k1, v1)

--| Writes `msg` at `.info` with the fields of the logger and 2 more.
fn (&Logger) info(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit(self.fields.span(), .info, msg, k1, v1, k2, v2)

--| Writes `msg` at `.info` with the fields of the logger and 3 more.
fn (&Logger) info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit(self.fields.span(), .info, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.info` with the fields of the logger and 4 more.
fn (&Logger) info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit(self.fields.span(), .info, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.info` with the fields of the logger and 5 more.
fn (&Logger) info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit(self.fields.span(), .info, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.info` with the fields of the logger and 6 more.
fn (&Logger) info(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit(self.fields.span(), .info, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.warn` with the fields of the logger.
fn (&Logger) warn(msg str):
    emit(self.fields.span(), .warn, msg)

--| Writes `msg` at `.warn` with the fields of the logger and 1 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1):
    emit(self.fields.span(), .warn, msg, k1, v1)

--| Writes `msg` at `.warn` with the fields of the logger and 2 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit(self.fields.span(), .warn, msg, k1, v1, k2, v2)

--| Writes `msg` at `.warn` with the fields of the logger and 3 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit(self.fields.span(), .warn, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.warn` with the fields of the logger and 4 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit(self.fields.span(), .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.warn` with the fields of the logger and 5 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit(self.fields.span(), .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.warn` with the fields of the logger and 6 more.
fn (&Logger) warn(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit(self.fields.span(), .warn, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

--| Writes `msg` at `.error` with the fields of the logger.
fn (&Logger) error(msg str):
    emit(self.fields.span(), .error, msg)

--| Writes `msg` at `.error` with the fields of the logger and 1 more.
fn (&Logger) error(msg str, k1 str, v1 %V1):
    emit(self.fields.span(), .error, msg, k1, v1)

--| Writes `msg` at `.error` with the fields of the logger and 2 more.
fn (&Logger) error(msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    emit(self.fields.span(), .error, msg, k1, v1, k2, v2)

--| Writes `msg` at `.error` with the fields of the logger and 3 more.
fn (&Logger) error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    emit(self.fields.span(), .error, msg, k1, v1, k2, v2, k3, v3)

--| Writes `msg` at `.error` with the fields of the logger and 4 more.
fn (&Logger) error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    emit(self.fields.span(), .error, msg, k1, v1, k2, v2, k3, v3, k4, v4)

--| Writes `msg` at `.error` with the fields of the logger and 5 more.
fn (&Logger) error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    emit(self.fields.span(), .error, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5)

--| Writes `msg` at `.error` with the fields of the logger and 6 more.
fn (&Logger) error(msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    emit(self.fields.span(), .error, msg, k1, v1, k2, v2, k3, v3, k4, v4, k5, v5, k6, v6)

-- Writing a line.

-fn emit(fields [&const]Field, level Level, msg str):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    put(&&line, fmt, k2, v2)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    put(&&line, fmt, k2, v2)
    put(&&line, fmt, k3, v3)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    put(&&line, fmt, k2, v2)
    put(&&line, fmt, k3, v3)
    put(&&line, fmt, k4, v4)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    put(&&line, fmt, k2, v2)
    put(&&line, fmt, k3, v3)
    put(&&line, fmt, k4, v4)
    put(&&line, fmt, k5, v5)
    finish(line, fmt)

-fn emit(fields [&const]Field, level Level, msg str, k1 str, v1 %V1, k2 str, v2 %V2, k3 str, v3 %V3, k4 str, v4 %V4, k5 str, v5 %V5, k6 str, v6 %V6):
    st := _snapshot()
    if int(level) < (st && 3):
        return
    fmt := (st >> 2) && 1
    var line str = start(level, msg, fields, st)
    put(&&line, fmt, k1, v1)
    put(&&line, fmt, k2, v2)
    put(&&line, fmt, k3, v3)
    put(&&line, fmt, k4, v4)
    put(&&line, fmt, k5, v5)
    put(&&line, fmt, k6, v6)
    finish(line, fmt)

-fn level_of(n int) -> Level:
    switch n:
        case 0: return .debug
        case 1: return .info
        case 2: return .warn
        else: return .error

-fn open_error(code int) -> Error:
    switch code:
        case 1: return error.NotFound
        case 2: return error.PermissionDenied
        case 3: return error.IsADirectory
        case 4: return error.NotADirectory
        case 5: return error.NoSpace
        case 6: return error.ReadOnly
        case 7: return error.NameTooLong
        case 8: return error.TooManyOpenFiles
        case 9: return error.InvalidArgument
        case 10: return error.Unsupported
        else: return error.Unknown

-- The start of a line: the time, the level, the message and the fields of a logger. `st` is the `_snapshot`.
-fn start(level Level, msg str, fields [&const]Field, st int) -> str:
    var line str = ''
    if ((st >> 2) && 1) == 0:
        if (st && 8) != 0:
            line = _stamp() + ' '
        line += label(level, (st && 64) != 0) + ' ' + text_str(msg, false)
        for 0..fields.len() |i|:
            line += fields[i].text
    else:
        line = '{'
        if (st && 8) != 0:
            line += '"time":"' + _stamp() + '",'
        line += '"level":"' + meta.enum_name(level) + '","msg":' + json_str(msg)
        for 0..fields.len() |i|:
            line += fields[i].json
    return line

-fn finish(line str, fmt int):
    if fmt == 0:
        _write(line + '\n')
    else:
        _write(line + '}\n')

-- The name of the level, five wide.
-fn label(level Level, color bool) -> str:
    switch level:
        case .debug: return if (color) '\x1b[90mDEBUG\x1b[0m' else 'DEBUG'
        case .info: return if (color) '\x1b[32mINFO\x1b[0m ' else 'INFO '
        case .warn: return if (color) '\x1b[33mWARN\x1b[0m ' else 'WARN '
        case .error: return if (color) '\x1b[1;31mERROR\x1b[0m' else 'ERROR'

-- Adds a field in the format `fmt` to `line`.
-fn put(line &&str, fmt int, key str, v %T):
    if fmt == 0:
        line.* += ' ' + text_str(key, true) + '=' + text_of(v)
    else:
        line.* += ',' + json_str(key) + ':' + json_of(v)

-fn field(key str, v %T) -> Field:
    return Field{text: ' ' + text_str(key, true) + '=' + text_of(v), json: ',' + json_str(key) + ':' + json_of(v)}

-- Values are read through a borrow, so that a value that cannot be copied (a `Map`) is not copied.

-fn text_of(v %T) -> str:
    #if type.is_instance_of(T, ExBorrow):
        return text_ref(&v.*)
    #else:
        #switch type.info(T):
            #case .borrow:
                return text_ref(v)
            #else:
                return text_ref(&v)

-fn json_of(v %T) -> str:
    #if type.is_instance_of(T, ExBorrow):
        return json_ref(&v.*)
    #else:
        #switch type.info(T):
            #case .borrow:
                return json_ref(v)
            #else:
                return json_ref(&v)

-- A value in the text format.
-fn text_ref(x &%T) -> str:
    #if T == str:
        return text_str(x.*, true)
    #else T == bool or T == error:
        return str(x.*)
    #else T == float or T == f32:
        return to_print_string(x.*)
    #else type.implements(T, Display):
        return text_str(x.text(), true)
    #else:
        #switch type.info(T):
            #case .int:
                return to_print_string(x.*)
            #case .raw:
                -- In decimal, as JSON writes it: a `byte` is a number here, not a character.
                return r64(x.*).fmt(.dec)
            #case .enum:
                return meta.enum_name(x.*)
            #case .option:
                if meta.is_none(x):
                    return 'none'
                payload := meta.access_option_payload(x.*)
                return text_ref(&payload)
            #case .ref:
                return text_ref(&x.*.*)
            #case .borrow:
                return text_ref(x.*)
            #else:
                return text_str(to_print_string(x), true)

-- A value in the JSON format. A value that JSON has no form for is the string of its `to_print_string`.
-fn json_ref(x &%T) -> str:
    #if T == str:
        return json_str(x.*)
    #else T == bool:
        return str(x.*)
    #else T == error:
        return json_str(str(x.*))
    #else T == float or T == f32:
        return json_float(float(x.*), to_print_string(x.*))
    #else type.implements(T, Display):
        return json_str(x.text())
    #else type.is_instance_of(T, Slice) or type.is_instance_of(T, Array) or type.is_instance_of(T, Span) or type.is_instance_of(T, ConstSpan):
        var out str = '['
        for 0..x.len() |i|:
            if i > 0:
                out += ','
            out += json_ref(&x[i])
        return out + ']'
    #else type.is_instance_of(T, Map):
        keys := x.keys()
        keys.sort()
        var out str = '{'
        for 0..keys.len() |i|:
            if i > 0:
                out += ','
            elem := x[keys[i]]
            out += json_str(key_text(keys[i])) + ':' + json_ref(&elem)
        return out + '}'
    #else:
        #switch type.info(T):
            #case .int:
                return to_print_string(x.*)
            #case .raw:
                return r64(x.*).fmt(.dec)
            #case .enum:
                return json_str(meta.enum_name(x.*))
            #case .option:
                if meta.is_none(x):
                    return 'null'
                payload := meta.access_option_payload(x.*)
                return json_ref(&payload)
            #case .vector:
                var out str = '['
                for 0..x.len() |i|:
                    if i > 0:
                        out += ','
                    out += json_ref(&x[i])
                return out + ']'
            #case .struct |info|:
                var out str = '{'
                var first bool = true
                #for 0..info.fields.len() |i|:
                    #field := info.fields[i]
                    #if !field.private:
                        if !first:
                            out += ','
                        first = false
                        out += json_str(#{field.name}) + ':' + json_ref(&meta.access(x, field.name))
                return out + '}'
            #case .choice:
                switch meta.choice_tag(x.*):
                    #for meta.enum_values(T.Tag) |Tag|:
                        case Tag:
                            #if meta.CasePayload[T, Tag] != void:
                                payload := meta.access_choice_case(x.*, Tag)
                                return '{' + json_str(#{meta.enum_case(Tag).name}) + ':' + json_ref(&payload) + '}'
                            #else:
                                return json_str(#{meta.enum_case(Tag).name})
            #case .ref:
                return json_ref(&x.*.*)
            #case .borrow:
                return json_ref(x.*)
            #else:
                return json_str(to_print_string(x))

-fn key_text(k %K) -> str:
    #if K == str:
        return k
    #else:
        return to_print_string(k)

-- A float: a JSON number, or the text of infinity and NaN as a string, as JSON has no form for them.
-fn json_float(f float, text str) -> str:
    if f != f or f - f != 0.0:
        return json_str(text)
    return text

-- A JSON string. Bytes that are not UTF-8 become U+FFFD, so that the line is valid JSON.
-fn json_str(s str) -> str:
    if str.is_utf8(s.span()):
        return json.encode(s)
    return json.encode(str.from_utf8_lossy(s.span()))

-- Text of the text format. It stays as it is unless it has a byte that must be escaped: a control character (C0,
-- DEL, C1), U+2028 and U+2029, which some viewers take as line breaks, a backslash, and a byte that is not UTF-8.
-- Those are written as `\n`, `\r`, `\t`, `\\`, `\x1b`, `\u0085`, `\u2028`, so that input cannot make a line of its own
-- or send codes to a terminal. With `quoted`, as for keys and values, the text is quoted as a JSON string also when it
-- is empty or has a space, `=` or `"`, so that it reads back as one field.
-fn text_str(s str, quoted bool) -> str:
    if quoted and s.len() == 0:
        return '""'
    -- `simple`: no ASCII byte that needs quotes or an escape. Bytes of 0x80 and up are looked at only when there are
    -- some, as letters of other scripts need neither.
    var simple bool = true
    var high bool = false
    for 0..s.len() |i|:
        c := s[i]
        if c >= 0x80:
            high = true
        else c < 0x20 or c == 0x7f or c == '\\':
            simple = false
            break
        else quoted and (c == ' ' or c == '=' or c == '"'):
            simple = false
            break
    if simple and (!high or !needs_escape(s)):
        return s
    var buf []byte = {}
    if quoted:
        buf.append('"')
    var i int = 0
    while i < s.len():
        c := s[i]
        if c < 0x80:
            if c == '\n':
                buf.append('\\n'.span())
            else c == '\r':
                buf.append('\\r'.span())
            else c == '\t':
                buf.append('\\t'.span())
            else c == '\\':
                buf.append('\\\\'.span())
            else c == '"' and quoted:
                buf.append('\\"'.span())
            else c < 0x20 or c == 0x7f:
                buf.append('\\x'.span())
                buf.append(HexDigits[int(c) >> 4])
                buf.append(HexDigits[int(c) && 15])
            else:
                buf.append(c)
            i += 1
            continue
        n := utf8_len(s, i)
        if n == 0:
            buf.append('\\x'.span())
            buf.append(HexDigits[int(c) >> 4])
            buf.append(HexDigits[int(c) && 15])
            i += 1
            continue
        if n == 2 and c == 0xc2 and s[i + 1] < 0xa0:
            buf.append('\\u00'.span())
            buf.append(HexDigits[int(s[i + 1]) >> 4])
            buf.append(HexDigits[int(s[i + 1]) && 15])
        else n == 3 and c == 0xe2 and s[i + 1] == 0x80 and (s[i + 2] == 0xa8 or s[i + 2] == 0xa9):
            buf.append((if (s[i + 2] == 0xa8) '\\u2028' else '\\u2029').span())
        else:
            for i..i + n |j|:
                buf.append(s[j])
        i += n
    if quoted:
        buf.append('"')
    return str(buf)

-- Whether text with only printable ASCII besides bytes of 0x80 and up has something to escape.
-fn needs_escape(s str) -> bool:
    var i int = 0
    while i < s.len():
        c := s[i]
        if c < 0x80:
            if c < 0x20 or c == 0x7f or c == '\\':
                return true
            i += 1
            continue
        n := utf8_len(s, i)
        if n == 0:
            return true
        if n == 2 and c == 0xc2 and s[i + 1] < 0xa0:
            return true
        if n == 3 and c == 0xe2 and s[i + 1] == 0x80 and (s[i + 2] == 0xa8 or s[i + 2] == 0xa9):
            return true
        i += n
    return false

-- The length of the valid UTF-8 sequence at `i`, or 0 when the bytes there are not one.
-fn utf8_len(s str, i int) -> int:
    c := s[i]
    var n int = 0
    if c >= 0xc2 and c <= 0xdf:
        n = 2
    else c >= 0xe0 and c <= 0xef:
        n = 3
    else c >= 0xf0 and c <= 0xf4:
        n = 4
    else:
        return 0
    if i + n > s.len():
        return 0
    if !str.is_utf8(s[i..i + n].span()):
        return 0
    return n

-const HexDigits = '0123456789abcdef'

#[bind] -fn _snapshot() -> int
#[bind] -fn _setup(level int, format int, time bool, out int, path str) -> int
#[bind] -fn _set_level(level int)
#[bind] -fn _stamp() -> str
#[bind] -fn _write(line str)
