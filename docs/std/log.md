# log

Leveled and structured logs, like Go's `log/slog` and Python's `logging`. A line has a level, a message and key-value
fields. It goes to stderr by default, as text for people or as JSON Lines for programs.

```cy
use log

log.info('served', 'path', '/users', 'ms', 12)
--> 2027-01-02T08:06:50.378Z INFO  served path=/users ms=12
log.debug('cache miss')    -- below the default level: not written

req := log.with('request_id', '7f3a')
req.warn('slow', 'ms', 900)
--> 2027-01-02T08:06:50.379Z WARN  slow request_id=7f3a ms=900
```

## API

| Name | What it does |
| --- | --- |
| `debug(msg, ...)`, `info`, `warn`, `error` | Write a line with up to six key-value pairs after the message. |
| `at(level, msg, ...)` | The same, with the level chosen at run time. |
| `with(key, value, ...)` | A `Logger` whose lines all have these fields. It has the same methods and `with`. |
| `setup(Options)` | `level`, `format` (`.text` or `.json`), `time`, `out` (`.stderr` or `.stdout`), `file`. `log.Error` when the file cannot be opened. |
| `set_level(level)`, `level()`, `format()` | Change or read the least level, and read the format. |
| `enabled(level)` | Whether a line at `level` is written. |
| `parse_level(name)` | `debug`, `info`, `warn` or `warning`, `error` in any case, or `none`. |

`cyber doc --api log` prints every signature.

## Formats

The text format puts the time (UTC, milliseconds), the level and the message first, then `key=value` for each field.
The level has a color when the stream shows colors. The JSON format writes one object a line, with `time`, `level` and
`msg` first:

```cy
use log

log.setup({format: .json, time: false})!
log.info('served', 'path', '/users', 'ms', 12)
--> {"level":"info","msg":"served","path":"/users","ms":12}
```

Values of any type can go in a field:

| Value | Text | JSON |
| --- | --- | --- |
| `str` | as it is, quoted and escaped when it is empty or has a space, `=`, `"`, `\` or a byte to escape | a string; bytes that are not UTF-8 become U+FFFD |
| numbers, `bool` | in decimal, also `byte` and `r64` | numbers, `true` and `false`; infinity and NaN as the strings `"inf"` and `"nan"` |
| errors | `error.NotFound` | `"error.NotFound"` |
| a type with `text()` (`Display`), such as `time.Duration` | its text | its text as a string |
| enums | the case name | the case name as a string |
| options | the value, or `none` | the value, or `null` |
| `^T` and borrows (`&x`, `&&x`) | the value | the value |
| structs, lists, spans, fixed arrays, choices, a borrow of a `Map` | `to_print_string`, quoted when it has a space | an object or an array (public fields, `Map` keys sorted) |
| functions, pointers, trait objects | `to_print_string` | its string |

## Settings

`setup` sets every setting at once, from the defaults of `Options`: `setup({format: .json})` after `set_level(.debug)`
writes from `.info` again. Read the level from the environment yourself; the module reads no variable on its own:

```cy
use log
use os

level := log.parse_level(os.get_env('LOG_LEVEL') ?else 'info') ?else log.Level.info
log.setup({level: level, format: .json})!
```

The settings belong to the process, not to a thread: a spawned thread writes with the settings of the main thread, and
each line is written whole, so lines of threads and fibers do not mix. A line that cannot be written to the file goes to
stderr, and one that cannot be written there is dropped: logging never fails a program.

## Gotchas

The arguments of a call are computed before the level is checked, as there are no macros. Only the turning of values
into text is skipped. Put a costly value behind `log.enabled`:

```cy
use log

if log.enabled(.debug):
    log.debug('state', 'dump', 'a long text built here')
```

A call with an odd number of arguments after the message has no overload, so a key without a value is a compile error:
'Expected `1` arguments, found `2`, when calling the function `fn info(str) -> void`.' For more than six fields, put
some in a logger with `log.with` first. Keys are not checked for repeats: a field named `msg` or `level` is written as
it is.

In the text format, control characters (C0, DEL, C1), U+2028, U+2029, backslashes and bytes that are not UTF-8 are
written as escapes (`\n`, `\x1b`, `\u0085`, `\u2028`, `\\`, `\xff`), in the message and in keys and values. Input that
a program logs cannot make a line of its own or send codes to the terminal. The message is not quoted, so a message
built from input can look like it has fields (`login failed user=bob`): read the `json` format in programs.

`file` adds lines to the end of the file and creates it with mode 0644. There is no rotation. After a tool such as
logrotate moves the file, call `setup` again. On an error from opening the file, the settings stay as they were.

`use log` hides the builtin `log(x)` in the file that imports the module. That function sends a value to the host
program of an embedded VM. In an embedded VM, the lines for stderr and stdout go to the print functions that the host
sets, and are dropped when it sets none.

## Real programs

No program in [examples](../../examples) uses `log` yet.

## See also

[Logs](../docs.md#logs) in the manual, [term](term.md) for colors and [json](json.md) for the values of the JSON format.
