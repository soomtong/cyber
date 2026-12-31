# toml

Reads and writes TOML 1.1 documents, the usual format for a configuration file that people edit. Use `toml.decode`
to read a file into a struct. For data that programs exchange, use [json](json.md).

```cy
use test
use toml

type Server:
    host str
    port int = 8080

type Config:
    title  str
    server Server

text := '''
title = "demo"

[server]
host = "a.example"
'''
cfg := toml.decode(Config, text)!
test.eq('demo', cfg.title)
test.eq(8080, cfg.server.port)
```

## API

| Name | What it does |
| --- | --- |
| `decode(T, text)`, `decode(T, text, &&diag)` | Reads a document into a type. `diag` tells where and why. |
| `decode(T, text, {ignore_unknown: false})` | Refuses a key that no field takes with `error.UnknownField`. |
| `parse(text)` | Gives a `toml.Table` for a document of unknown shape. |
| `to(T, value)`, `from(x)` | Converts between a `toml.Value` and a Cyber value. |
| `encode(x)`, `stringify(table)` | Writes a struct, a `Map` or a `Table` as a document. |
| `table.get(key)`, `set`, `remove`, `keys` | The entries of a `Table`, in the order of the document. |
| `v.get(key)`, `v.at(i)`, `v['key']`, `v[0]` | Members of a `Value`. The `[]` forms panic when there is none. |
| `LocalDateTime`, `LocalTime`, `OffsetDateTime` | The date and time types that `time` does not have. |

`cyber doc --api toml` prints every signature.

## Gotchas

A misspelled key is not an error by default. The field takes its default, or `none`, and the key is listed in
`diag.unknown`. Check it, or pass `{ignore_unknown: false}`, if a wrong setting must be refused. Keys are not listed for a `Map` or a `Table`, which
take all of them.

```cy
use test
use toml

type Config:
    port int = 8080

var diag toml.Diag = {}
cfg := toml.decode(Config, 'prot = 22\n', &&diag)!
test.eq(8080, cfg.port)
test.eq(1, diag.unknown.len())
test.eq('$.prot', diag.unknown[0])
```

`v['key']` panics when the key is missing, unlike `json`, where it gives `null`. `parse` returns a `Table`, which
has `get` and no `[]`. Wrap it as `toml.Value.table(t)` to use `[]`.

```cy
use test
use toml

t := toml.parse('[server]\nport = 80\n')!
test.eq(true, t.get('nope') == none)
doc := toml.Value.table(t)
test.eq(80, doc['server']['port'].as_int().?)
```

Types are strict. A float does not read into an `int` field (`port = 8080.0` is `error.Type`), though an integer
reads into a `float` field. A string does not read into a number, a `bool` or a date.

A key after a `[server]` header belongs to `server`, even after a blank line. Put the top-level keys before the first
header. In a `"..."` string a backslash starts an escape, so write a Windows path or a regular expression in `'...'`.

```cy
use test
use toml

type Port:
    port int

test.eq(error.Type, toml.decode(Port, 'port = 8080.0').unwrap_error())
test.eq(error.Syntax, toml.parse('dir = "C:\\Users"').unwrap_error())
_ = toml.parse("dir = 'C:\\Users'")!
```

TOML has no null. `encode` leaves out a struct field or `Map` entry that is `none`, and returns `error.Type` for a
`none` in an array, for an `r64` of 2^63 or more, and for a value that is not a table at the top (`toml.encode(5)`).

Writing a file back drops its comments and layout. `encode` writes the plain keys of a table first, then its sections.

A leading byte order mark is skipped. An integer beyond `int`, the year 0000 and a leap second are `error.Syntax`.
Arrays and inline tables nest up to 256 levels. An offset date and time on the first or the last day of TOML's range
does not fit `time.DateTime` (`error.Overflow`); `toml.OffsetDateTime` holds it.

`use toml` also loads `time`, which adds a few milliseconds to the start of a script.

## Real programs

- [csv_check.cy](../../examples/csv_check.cy): a schema in TOML, checked in full before the table is read.

It reads the file into a type that mirrors it, reports where it is wrong, and refuses unknown keys.
From [examples/csv_check.cy](../../examples/csv_check.cy):
```cy
    var diag toml.Diag = {}
    spec := toml.decode(SchemaSpec, text, &&diag) !else:
        where := if (diag.path != '') diag.path else 'line %{diag.line}'
        fail('%{name}: %{where}: %{diag.msg}')
    -- A misspelled key would leave a check out without a word.
    if diag.unknown.len() > 0:
        fail('%{name}: unknown keys: %{diag.unknown.join(', ')}')
```

## See also

[TOML](../docs.md#toml) in the manual, [json](json.md), [time](time.md) and [os](os.md) to read the file.
