-- Converts a table between CSV, TSV, JSON, JSON Lines and TOON. The format comes from the extension of the file, or
-- from `-from=`, and the result goes to stdout in the format of `-to=` (JSON by default):
--   cyber examples/table_convert.cy cities.csv
--   cyber examples/table_convert.cy -to=csv -cols=name,geo.lat cities.json
--   curl -s https://example.com/users.json | cyber examples/table_convert.cy -from=json -to=toon
--   cyber examples/table_convert.cy
-- Without a file and `-from=` it converts a built-in table to every format. CSV holds only text, so a cell with exactly
-- the text that JSON writes for a number, `true` or `false` becomes that value, and an empty cell becomes `null`. `007`
-- and `1.50` stay text, as a number would lose their zeros. `-text` keeps every cell as it is. The other way, an object
-- in a row is spread over columns with dotted names (`geo.lat`), and a list is written into its cell as JSON.
use csv
use json
use os
use path
use toon

type Format enum:
    case csv
    case tsv
    case json
    case jsonl
    case toon

const FormatNames = 'csv, tsv, json, jsonl or toon'

const Sample = '''[
  {"name": "Seoul", "country": "KR", "geo": {"lat": 37.57, "lon": 126.98}, "tags": ["capital", "river"]},
  {"name": "Busan", "country": "KR", "geo": {"lat": 35.18, "lon": 129.08}, "port": true},
  {"name": "Paris, Texas", "country": "US", "geo": {"lat": 33.66, "lon": -95.56}, "zip": "75460"}
]'''

-- A table that was read: each row is an object, and a row can miss some of the columns.
type Table:
    cols []str
    rows []json.Object

fn (&&Table) add(row json.Object):
    for row.entries |e|:
        if !self.cols.contains(e.key):
            self.cols += e.key
    self.rows += row

fn parse_format(name str) -> ?Format:
    switch name:
        case 'csv': return Format.csv
        case 'tsv': return Format.tsv
        case 'json': return Format.json
        case 'jsonl', 'ndjson': return Format.jsonl
        case 'toon': return Format.toon
        else: return none

fn csv_options(f Format) -> csv.Options:
    return {sep: if (f == .tsv) '\t' else ','}

-- The value of a CSV cell. Only the text that JSON would write for a value becomes that value.
fn cell_value(text str) -> json.Value:
    if text == '':
        return .null
    v := json.parse(text) !else return .str(text)
    switch v:
        case .bool, .int, .float, .number: return if (json.stringify(v) == text) v else .str(text)
        else: return .str(text)

-- The text of a value in a CSV cell.
fn cell_text(v json.Value) -> str:
    switch v:
        case .null: return ''
        case .str |s|: return s
        else: return json.stringify(v)

-- Adds the members of `obj` to `row`. The members of an object inside it get names of the form `prefix.name`.
fn flatten(obj json.Object, prefix str, row &&json.Object):
    for obj.entries |e|:
        key := prefix + e.key
        if e.value.as_object() |inner|:
            if inner.len() > 0:
                flatten(inner, key + '.', row)
                continue
        if row.contains(key):
            fail('Two members of a row would both be the column `%{key}`.')
        row.set(key, e.value)

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(1)

-- The rows of a JSON value: a list of objects, or one object as a table of one row.
fn rows_of(v json.Value, name str) -> Table:
    res := Table{cols: {}, rows: {}}
    if v.as_object() |obj|:
        res.add(obj)
        return res
    items := v.as_array() ?else fail('%{name}: expected a list of objects, found %{v.kind()}.')
    for items |i, item|:
        res.add(item.as_object() ?else fail('%{name}: row %{i + 1} is not an object but %{item.kind()}.'))
    return res

fn read_table(text str, f Format, name str, keep_text bool) -> Table:
    switch f:
        case .csv, .tsv:
            var diag csv.Diag = {}
            lines := csv.parse(text, csv_options(f), &&diag) !else fail('%{name}:%{diag.line}: %{diag.msg}')
            res := Table{cols: {}, rows: {}}
            if lines.len() == 0:
                return res
            for lines[0] |col|:
                if res.cols.contains(col):
                    fail('%{name}: the column `%{col}` is there twice.')
                res.cols += col
            for lines[1..] |i, line|:
                if line.len() != res.cols.len():
                    fail('%{name}: row %{i + 1} has %{line.len()} fields, the header has %{res.cols.len()}.')
                row := json.Object{}
                for line |j, cell|:
                    row.set(res.cols[j], if (keep_text) json.Value.str(cell) else cell_value(cell))
                res.rows += row
            return res
        case .json:
            var diag json.Diag = {}
            v := json.parse(text, &&diag) !else fail('%{name}:%{diag.line}:%{diag.col}: %{diag.msg}')
            return rows_of(v, name)
        case .jsonl:
            items := []json.Value{}
            for text.lines() |i, line|:
                if line.trim() == '':
                    continue
                var diag json.Diag = {}
                items += json.parse(line, &&diag) !else fail('%{name}:%{i + 1}:%{diag.col}: %{diag.msg}')
            return rows_of(.array(items), name)
        case .toon:
            var diag json.Diag = {}
            v := toon.decode(text, &&diag) !else fail('%{name}:%{diag.line}:%{diag.col}: %{diag.msg}')
            return rows_of(v, name)

fn write_table(t &Table, f Format) -> str:
    switch f:
        case .csv, .tsv:
            var lines [][]str = {t.cols}
            for t.rows |row|:
                line := []str{}
                for t.cols |col|:
                    line += cell_text(row.get(col) ?else .null)
                lines += line
            return csv.format(lines, csv_options(f))
        case .json:
            return json.stringify(to_json(t), 2) + '\n'
        case .jsonl:
            out := ''
            for t.rows |row|:
                out += json.stringify(.object(row)) + '\n'
            return out
        case .toon:
            text := toon.encode(to_json(t)) !else |err|:
                fail('Cannot write TOON: %{err}')
            return text + '\n'

fn to_json(t &Table) -> json.Value:
    items := []json.Value{}
    for t.rows |row|:
        items += json.Value.object(row)
    return .array(items)

-- The table with an object in a row spread over dotted columns.
fn flat(t &Table) -> Table:
    res := Table{cols: {}, rows: {}}
    for t.rows |row|:
        out := json.Object{}
        flatten(row, '', &&out)
        res.add(out)
    -- A table without rows keeps its header.
    return if (t.rows.len() == 0) Table{cols: t.cols, rows: {}} else res

-- Only the columns `cols`, in that order.
fn pick(t &Table, cols []str) -> Table:
    res := Table{cols: cols, rows: {}}
    for cols |col|:
        if !t.cols.contains(col):
            fail('There is no column `%{col}`. Columns: %{t.cols.join(', ')}')
    for t.rows |row|:
        out := json.Object{}
        for cols |col|:
            out.set(col, row.get(col) ?else .null)
        res.rows += out
    return res

fn demo():
    t := rows_of(json.parse(Sample) !else fail('The sample is not JSON.'), 'sample')
    for {Format.csv, .tsv, .jsonl, .toon} |f|:
        print('-- %{f}')
        print(if (f == .csv or f == .tsv) write_table(&flat(&t), f) else write_table(&t, f))

fn main() -> !void:
    args := os.parse_args({'from', 'to', 'cols', 'text'})
    files := args.rest[1..]
    if files.len() == 0 and !args.contains('from'):
        demo()
        return
    if files.len() > 1:
        fail('Give one file.')
    name := if (files.len() == 1) files[0] else 'stdin'
    ext := path.ext(name).trim_left('.')
    from := parse_format(args.get('from') ?else ext) ?else fail('Give the format of %{name} with `-from=`: %{FormatNames}.')
    to := parse_format(args.get('to') ?else 'json') ?else fail('`-to=` takes %{FormatNames}.')
    text := (if (files.len() == 1) os.read_file(name) else os.read_stdin()) !else |err|:
        fail('%{name}: %{err}')

    t := read_table(text, from, name, args.contains('text'))
    if to == .csv or to == .tsv or args.contains('cols'):
        t = flat(&t)
    if args.get('cols') |cols|:
        t = pick(&t, cols.split(','))
    os.stdout().write_all(write_table(&t, to))!
