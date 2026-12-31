# csv

Reads and writes CSV (RFC 4180), and TSV with other options. Use it instead of `split(',')`, which breaks on quoted
commas and line breaks. `csv.decode` reads rows into a struct by the names of the header row.

```cy
use csv
use test

type City:
    name       str
    population int
    area       ?float

cities := csv.decode(City, 'name,population,area\nSeoul,9411000,605.2\n"Busan, KR",3329000,\n')!
test.eq('Busan, KR', cities[1].name)
test.eq(true, cities[1].area == none)
test.eq('name,population,area\nSeoul,9411000,605.2\n"Busan, KR",3329000,\n', csv.encode(cities))
```

## API

| Name | What it does |
| --- | --- |
| `parse(text)`, `parse(text, opts, &&diag)` | All rows as `[][]str`, the header included. |
| `parse_rows(text)` | Rows with the line where each starts, for messages. |
| `decode(T, text)` | The rows after the header as values of the struct `T`. |
| `decode(T, text, {strict: true, ignore_unknown: false})` | Bool only `true`/`false`, no spaces around a non-text cell, no unknown or doubled column. |
| `format(rows)`, `format_row(fields)` | Rows to text, or one line without its line break. |
| `encode(records)` | A header and a line for each struct. |
| `Options{sep, quote, comment, trim, crlf, keep_blank, strict, ignore_unknown}` | The format. `{sep: '\t'}` is TSV. |
| `Diag{msg, line, column}` | Where `parse` or `decode` failed. |

`cyber doc --api csv` prints every signature.

## Gotchas

`parse` does not check the width of rows. A short row panics when you index past its end, so compare `row.len()`
with the header first. `decode` checks this (`error.FieldCount`).

Spaces are part of a field, also in the header. `name, age` has a column ` age`, which the field `age` does not
match. Use `{trim: true}`.

```cy
use csv
use test

type P:
    name str
    age  int

rows := csv.parse('a,b\n1\n')!
test.eq(1, rows[1].len())
text := 'name, age\nAda, 36\n'
test.eq(error.MissingField, csv.decode(P, text).unwrap_error())
test.eq(36, csv.decode(P, text, {trim: true})![0].age)
```

Blank lines are skipped, so in a table of one column an empty cell disappears. `{keep_blank: true}` keeps it as a
row of one empty field. A byte order mark at the start is dropped, and lines can end with `\n`, `\r\n` or `\r`.

`format` ends lines with `\n`. Python's `csv` and RFC 4180 use `\r\n`: pass `{crlf: true}`.

`decode` gives `[]`, not an error, for an empty text, even when columns are required. Columns that no field names
are skipped, and of two columns with one name the first is read.

An empty cell gives the default value of the field, or `none` for an optional. Without either, a `str` field gets
`''` and a number field is `error.Type`. A `bool` takes only `true`, `false`, `1` and `0`, in any case. A leading
zero is lost in an `int` field, so keep a zip code or an ID as `str`.

```cy
use csv
use test

type R:
    zip   str
    count int = 0

r := csv.decode(R, 'zip,count\n007,\n')!
test.eq('007', r[0].zip)
test.eq(0, r[0].count)

type Flag:
    ok bool

test.eq(error.Type, csv.decode(Flag, 'ok\nyes\n').unwrap_error())
```

A quoted field that does not end, or text after its closing quote, is `error.Syntax`. A quote inside an unquoted
field is plain text. The separator, quote and comment are single ASCII bytes that differ; other `Options` panic.

`format` quotes only what CSV needs. It does not protect a spreadsheet from formulas: a cell such as `=1+1` is
written as it is, and Excel evaluates it. Escape untrusted text yourself when the file is opened in a spreadsheet.

The whole text is in memory. For a large output, write it row by row with `format_row`.

## Real programs

- [col_stats.cy](../../examples/col_stats.cy): statistics of the number columns of a CSV or TSV file.
- [table_join.cy](../../examples/table_join.cy): `JOIN` and `GROUP BY`, with `format_row` as a key of many columns.
- [csv_check.cy](../../examples/csv_check.cy): `parse_rows` for line numbers, and `keep_blank` for one column.
- [table_convert.cy](../../examples/table_convert.cy): CSV and TSV to JSON and back, keeping `007` as text.

Reading with a chosen separator, and checking the widths.
From [examples/col_stats.cy](../../examples/col_stats.cy):
```cy
    var diag csv.Diag = {}
    opts := csv.Options{sep: if (tsv) '\t' else ','}
    rows := csv.parse(text, opts, &&diag) !else fail('%{name}:%{diag.line}: %{diag.msg}')
    if rows.len() == 0:
        fail('%{name} is empty.')
    for rows[1..] |i, row|:
        if row.len() != rows[0].len():
            fail('%{name}: row %{i + 2} has %{row.len()} cells, the header %{rows[0].len()}.')
```

## See also

[CSV](../docs.md#csv) in the manual and [json](json.md).
