# toon

Encodes and decodes [TOON](https://github.com/toon-format/spec) (spec v4.4), a line-based form of JSON data that
takes fewer tokens in an LLM prompt, above all for arrays of uniform objects. For files and APIs that others read,
use [json](json.md).

```cy
use json
use test
use toon

v := json.parse('{"users": [{"id": 1, "name": "Ada"}, {"id": 2, "name": "Bob"}]}')!
text := toon.encode(v)!
test.eq('users[2]{id,name}:\n  1,Ada\n  2,Bob', text)
test.eq(true, v.eq(toon.decode(text)!))
```

## API

| Name | What it does |
| --- | --- |
| `encode(value)`, `encode(value, opts)` | A `json.Value` to TOON text. |
| `decode(text)`, `decode(text, opts, &&diag)` | TOON text to a `json.Value`. |
| `from_json(text)`, `to_json(text)` | Converts between JSON text and TOON text. |
| `EncodeOptions{indent, delim}` | Spaces per level (2), and `.comma`, `.tab` or `.pipe`. |
| `DecodeOptions{indent, strict, exact}` | Spaces per level (2), strict checks (on), numbers kept as text (off). |

`cyber doc --api toon` prints every signature.

## Gotchas

`encode` takes a `json.Value`, and there is no `toon.decode(T, ...)`. Go through `json` for your own types:
`toon.encode(json.from(x))` and `json.to(T, toon.decode(text)!)`.

```cy
use json
use test
use toon

type User:
    id   int
    name str

text := toon.encode(json.from(User{id: 1, name: 'Ada'}))!
test.eq('id: 1\nname: Ada', text)
u := json.to(User, toon.decode(text)!)!
test.eq('Ada', u.name)
```

Most free text is valid TOON. A sentence decodes as one string, and an empty text as `{}`. When you read an answer
from a model, check the shape of the result, for example with `json.to`, and do not rely on a syntax error alone.

```cy
use json
use test
use toon

test.eq('"Sorry, I cannot do that."', json.stringify(toon.decode('Sorry, I cannot do that.')!))
test.eq('{}', json.stringify(toon.decode('')!))
```

Decoding is strict by default. A wrong declared length or a duplicate key is `error.Syntax`, which catches a cut
off answer. `{strict: false}` accepts them, and then the last duplicate wins.

`decode` does not detect the indent. A text written with `indent: 4` needs `{indent: 4}` to read back.

```cy
use json
use test
use toon

test.eq(error.Syntax, toon.decode('tags[3]: a,b').unwrap_error())

v := json.parse('{"a": {"b": {"c": 1}}}')!
text := toon.encode(v, {indent: 4})!
test.eq(error.Syntax, toon.decode(text).unwrap_error())
var diag json.Diag = {}
test.eq(true, v.eq(toon.decode(text, {indent: 4}, &&diag)!))
```

A string that looks like a number, `true`, `false` or `null` is written in quotes, so that it stays a string. In text
written by hand, `05` is the string `"05"`, but `42` is a number.

As with `json`, NaN and infinities are written as `null`. `encode` returns `error.Unicode` for a string that is not
UTF-8 and `error.Range` for an `indent` below 1.

## Real programs

- [table_convert.cy](../../examples/table_convert.cy): reads and writes tables as TOON, CSV and JSON.

From [examples/table_convert.cy](../../examples/table_convert.cy):
```cy
        case .toon:
            var diag json.Diag = {}
            v := toon.decode(text, &&diag) !else fail('%{name}:%{diag.line}:%{diag.col}: %{diag.msg}')
            return rows_of(v, name)
```

From [examples/table_convert.cy](../../examples/table_convert.cy):
```cy
        case .toon:
            text := toon.encode(to_json(t)) !else |err|:
                fail('Cannot write TOON: %{err}')
            return text + '\n'
```

## See also

[JSON and TOON](../docs.md#json-and-toon) in the manual and [json](json.md).
