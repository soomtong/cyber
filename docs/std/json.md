# json

Parses and writes JSON (RFC 8259), and converts between JSON and Cyber types. Use `json.decode` when you know the
shape of the data and `json.parse` when you do not. Its `json.Value` is also the data model of [toon](toon.md).

```cy
use json
use test

type User:
    id    int
    name  str
    email ?str

u := json.decode(User, '{"id": 7, "name": "Ada"}')!
test.eq('Ada', u.name)
test.eq(true, u.email == none)
test.eq('{"id":7,"name":"Ada","email":null}', json.encode(u))

v := json.parse('{"tags": ["a", "b"]}')!
test.eq('b', v['tags'][1].as_str().?)
```

## API

| Name | What it does |
| --- | --- |
| `parse(src)`, `parse(src, &&diag)` | Text to `Value`. `diag` gets the line, column and reason. |
| `decode(T, src)`, `to(T, value)` | Text or `Value` to a Cyber type. `diag.path` tells which member failed. |
| `decode(T, src, opts)`, `to(T, value, opts)` | With `DecodeOptions`: `strict` and `ignore_unknown: false` for the input of an API. |
| `parse(src, {comments: true, trailing_commas: true})` | JSONC, as settings files write it. `DecodeOptions` has both too. |
| `parse_lines(src)`, `decode_lines(T, src)` | JSON Lines (NDJSON): a value on each line; `diag.line` is the line. |
| `stringify(value)`, `stringify(value, indent)` | `Value` to compact or indented text. |
| `encode(x)`, `from(x)` | A Cyber value to text or to a `Value`. |
| `v['key']`, `v[i]`, `v.get(key)`, `v.at(i)` | Members and elements, with `Value.null` or `none` when missing. |
| `v.as_str()`, `as_int()`, `as_float()`, `as_array()`, `as_object()` | The payload, or `none` for another kind. |
| `o.set(key, value)`, `get`, `remove`, `keys` | A `json.Object`, which keeps the order of its keys. |
| `object(entries)`, `array(elems)`, `a.eq(b)` | Build values, and compare them by the JSON model. |

`cyber doc --api json` prints every signature.

## Gotchas

`v['key']` never fails. A missing key, a wrong index and indexing a string all give `Value.null`, so a misspelled
name looks like a `null` in the data. Use `get` to tell them apart. A `json.Object` has `get` but no `[]`.

A `Value` is not its payload. `print(v['name'])` writes `Value.str('Ada')`. Take the payload with `as_str` and the
others.

```cy
use json
use test

v := json.parse('{"name": "Ada", "email": null}')!
test.eq(true, v['nmae'].is_null())
test.eq(true, v.get('nmae') == none)
test.eq(false, v.get('email') == none)
test.eq("Value.str('Ada')", '%{v['name']}')
test.eq('Ada', v['name'].as_str().?)
```

`as_int` does not convert: `1.0` in the text is a `float`, and `as_int` gives `none` for it. `stringify` writes a
whole float without `.0`, so a float can come back as an `int`. `as_float` accepts both, and `json.to(int, v)`
accepts a whole float.

```cy
use json
use test

v := json.parse('1.0')!
test.eq(true, v.as_int() == none)
test.eq(1, json.to(int, v)!)
test.eq('1', json.stringify(v))
test.eq(1, json.parse('1')!.as_int().?)
```

`==` compares the case and the payload, including the order of object keys. `a.eq(b)` compares as JSON, where `1`
equals `1.0`.

`as_array` and `as_object` return copies. A change to one does not change the value that it came from. Build the new
value again with `json.Value.object(obj)`.

```cy
use json
use test

v := json.parse('{"a": 1}')!
obj := v.as_object().?
obj.set('b', json.Value.int(2))
test.eq('{"a":1}', json.stringify(v))
test.eq('{"a":1,"b":2}', json.stringify(json.Value.object(obj)))
```

`decode` ignores members that no field takes, and unlike [toml](toml.md) does not list them. A misspelled optional
or defaulted member is silently lost; `{ignore_unknown: false}` makes it `error.UnknownField`. `decode` also does not
turn `"5"` into an `int` (`error.Type`), though a `str` field takes a number as its text and an integer field takes
`2.0`. `{strict: true}` refuses both, and a key that an object has twice, as the body of a request should be read.

The parser takes strict JSON only: no comments, trailing commas, `NaN` or byte order mark, and one value per text.
For JSON Lines, parse each line. Strip a BOM from a file that a Windows editor saved. Nesting is limited to 256
levels (`json.MaxDepth`). A duplicate key keeps its first position and takes the last value.

```cy
use json
use test

test.eq(error.Syntax, json.parse('{"a": 1,}').unwrap_error())
test.eq(error.Syntax, json.parse('\xef\xbb\xbf{}').unwrap_error())
test.eq(error.Syntax, json.parse('{"a":1}\n{"a":2}').unwrap_error())
test.eq('{"a":2}', json.stringify(json.parse('{"a":1,"a":2}')!))
```

`stringify` writes NaN and infinities as `null` without an error. An integer beyond `int` parses as
`Value.number`, its text: it reads into a `str` without loss, and into an `int` it is `error.Overflow`.

```cy
use json
use math
use test

test.eq('null', json.stringify(json.Value.float(math.nan)))
big := '12345678901234567890'
test.eq(big, json.decode(str, big)!)
test.eq(error.Overflow, json.decode(int, big).unwrap_error())
```

`from` and `encode` sort the keys of a `Map`, and keep struct fields in declaration order. Pass a borrow for a value
that cannot be copied: `json.encode(&map)`.

## Real programs

- [json_query.cy](../../examples/json_query.cy): a small `jq`, which walks and builds `json.Value` of any shape.
- [table_convert.cy](../../examples/table_convert.cy): JSON and JSON Lines input and output, keeping column order.
- [csv_check.cy](../../examples/csv_check.cy): writes each problem as a line of JSON with `json.encode`.

JSON Lines, with the place of a bad line in the message.
From [examples/table_convert.cy](../../examples/table_convert.cy):
```cy
            items := []json.Value{}
            for text.lines() |i, line|:
                if line.trim() == '':
                    continue
                var diag json.Diag = {}
                items += json.parse(line, &&diag) !else fail('%{name}:%{i + 1}:%{diag.col}: %{diag.msg}')
            return rows_of(.array(items), name)
```

## See also

[JSON and TOON](../docs.md#json-and-toon) in the manual, [toon](toon.md), [toml](toml.md), [cbor](cbor.md) and
[csv](csv.md).
