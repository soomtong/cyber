-- Converts a table between CSV, TSV, JSON, JSON Lines and TOON. The domain version of `examples/table_convert.cy`: every
-- format is read into one `Table`, which is flattened and cut down there, and written from it, so no format knows of
-- another. The format comes from the extension of the file, or from `-from=`, and the result goes to stdout in the
-- format of `-to=` (JSON by default):
--   cyber examples/data/table_convert.cy cities.csv
--   cyber examples/data/table_convert.cy -to=csv -cols=name,geo.lat cities.json
--   curl -s https://example.com/users.json | cyber examples/data/table_convert.cy -from=json -to=toon
--   cyber examples/data/table_convert.cy
-- Without a file and `-from=` it converts a built-in table to every format. CSV holds only text, so a cell with exactly
-- the text that JSON writes for a number, `true` or `false` becomes that value, and an empty cell becomes `null`. `007`
-- and `1.50` stay text, as a number would lose their zeros. `-text` keeps every cell as it is. The other way, an object
-- in a row is spread over columns with dotted names (`geo.lat`), and a list is written into its cell as JSON.
use csv
use json
use os
use path
use toon

-- Domain

-- Each row is an object, and a row can miss some of the columns.
type Table:
    cols []str = {}
    rows []json.Object = {}

fn (&&Table) add(row json.Object):
    for row.entries |e|:
        if !self.cols.contains(e.key):
            self.cols += e.key
    self.rows += row

type Flattened enum:
    case table Table
    -- Two members of a row would both be this column.
    case collision str

-- The table with an object in a row spread over dotted columns.
fn (&Table) flat() -> Flattened:
    -- A table without rows keeps its header.
    if self.rows.len() == 0:
        return .table(self.*)
    res := Table{}
    for self.rows |row|:
        out := json.Object{}
        if flatten(row, '', &&out) |key|:
            return .collision(key)
        res.add(out)
    return .table(res)

-- Adds the members of `obj` to `row`. The members of an object inside it get names of the form `prefix.name`. Returns
-- the name that `row` has already, if there is one.
fn flatten(obj json.Object, prefix str, row &&json.Object) -> ?str:
    for obj.entries |e|:
        key := prefix + e.key
        if e.value.as_object() |inner|:
            if inner.len() > 0:
                if flatten(inner, key + '.', row) |taken|:
                    return taken
                continue
        if row.contains(key):
            return key
        row.set(key, e.value)
    return none

-- The first of `cols` that the table does not have.
fn (&Table) missing(cols []str) -> ?str:
    for cols |col|:
        if !self.cols.contains(col):
            return col
    return none

-- Only the columns `cols`, in that order. A row without one of them gets a `null` there.
fn (&Table) pick(cols []str) -> Table:
    res := Table{cols: cols}
    for self.rows |row|:
        out := json.Object{}
        for cols |col|:
            out.set(col, row.get(col) ?else .null)
        res.rows += out
    return res

type Format enum:
    case csv
    case tsv
    case json
    case jsonl
    case toon

-- Whether a cell can only hold text, so that an object in a row needs columns of its own.
fn (Format) holds_text() -> bool:
    return self == .csv or self == .tsv

-- Reading

fn Format::parse(name str) -> ?Format:
    return if (name == 'ndjson') .jsonl else Format.from_name(name)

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

type TableRead enum:
    case table Table
    case mistake Mistake

type Mistake enum:
    case bad_line BadLine
    case bad_char BadChar
    case twice str
    case uneven Uneven
    -- These two hold the kind of JSON value that was there.
    case not_a_list str
    case not_an_object NotAnObject

type BadLine(line int, why str)
type BadChar(line int, col int, why str)
type Uneven(row int, cells int, header int)
type NotAnObject(row int, kind str)

fn Table::parse(text str, f Format, keep_text bool) -> TableRead:
    var diag json.Diag = {}
    switch f:
        case .csv, .tsv:
            return parse_csv(text, csv_options(f), keep_text)
        case .json:
            v := json.parse(text, &&diag) !else return .mistake(.bad_char({diag.line, diag.col, diag.msg}))
            return rows_of(v)
        case .jsonl:
            items := []json.Value{}
            for text.lines() |i, line|:
                if line.trim() == '':
                    continue
                items += json.parse(line, &&diag) !else:
                    return .mistake(.bad_char({i + 1, diag.col, diag.msg}))
            return rows_of(.array(items))
        case .toon:
            v := toon.decode(text, &&diag) !else return .mistake(.bad_char({diag.line, diag.col, diag.msg}))
            return rows_of(v)

-- `keep_text` leaves every cell a string.
fn parse_csv(text str, opts csv.Options, keep_text bool) -> TableRead:
    var diag csv.Diag = {}
    lines := csv.parse(text, opts, &&diag) !else return .mistake(.bad_line({diag.line, diag.msg}))
    res := Table{}
    if lines.len() == 0:
        return .table(res)
    for lines[0] |col|:
        if res.cols.contains(col):
            return .mistake(.twice(col))
        res.cols += col
    for lines[1..] |i, line|:
        if line.len() != res.cols.len():
            return .mistake(.uneven({i + 1, line.len(), res.cols.len()}))
        row := json.Object{}
        for line |j, cell|:
            row.set(res.cols[j], if (keep_text) json.Value.str(cell) else cell_value(cell))
        res.rows += row
    return .table(res)

-- The rows of a JSON value: a list of objects, or one object as a table of one row.
fn rows_of(v json.Value) -> TableRead:
    res := Table{}
    if v.as_object() |obj|:
        res.add(obj)
        return .table(res)
    items := v.as_array() ?else return .mistake(.not_a_list(v.kind()))
    for items |i, item|:
        res.add(item.as_object() ?else return .mistake(.not_an_object({i + 1, item.kind()})))
    return .table(res)

-- Words

const FormatNames = 'csv, tsv, json, jsonl or toon'

-- The mistake in the file `name`.
fn (&Mistake) text(name str) -> str:
    return switch self.*:
        case .bad_line |m| => '%{name}:%{m.line}: %{m.why}'
        case .bad_char |m| => '%{name}:%{m.line}:%{m.col}: %{m.why}'
        case .twice |col| => '%{name}: the column `%{col}` is there twice.'
        case .uneven |m| => '%{name}: row %{m.row} has %{m.cells} fields, the header has %{m.header}.'
        case .not_a_list |kind| => '%{name}: expected a list of objects, found %{kind}.'
        case .not_an_object |m| => '%{name}: row %{m.row} is not an object but %{m.kind}.'

fn collision_text(key str) -> str:
    return 'Two members of a row would both be the column `%{key}`.'

fn (&Table) no_column(name str) -> str:
    return 'There is no column `%{name}`. Columns: %{self.cols.join(', ')}'

-- The text of a value in a CSV cell.
fn cell_text(v json.Value) -> str:
    return switch v:
        case .null => ''
        case .str |s| => s
        else => json.stringify(v)

fn (&Table) to_json() -> json.Value:
    items := []json.Value{}
    for self.rows |row|:
        items += json.Value.object(row)
    return .array(items)

-- The table written in a format. `toon.encode` is the one step that can fail.
fn (&Table) text(f Format) -> toon.EncodeError!str:
    switch f:
        case .csv, .tsv:
            lines := [][]str{self.cols}
            for self.rows |row|:
                line := []str{}
                for self.cols |col|:
                    line += cell_text(row.get(col) ?else .null)
                lines += line
            return csv.format(lines, csv_options(f))
        case .json:
            return json.stringify(self.to_json(), 2) + '\n'
        case .jsonl:
            out := ''
            for self.rows |row|:
                out += json.stringify(.object(row)) + '\n'
            return out
        case .toon:
            return toon.encode(self.to_json())! + '\n'

-- Program

const Sample = '''[
  {"name": "Seoul", "country": "KR", "geo": {"lat": 37.57, "lon": 126.98}, "tags": ["capital", "river"]},
  {"name": "Busan", "country": "KR", "geo": {"lat": 35.18, "lon": 129.08}, "port": true},
  {"name": "Paris, Texas", "country": "US", "geo": {"lat": 33.66, "lon": -95.56}, "zip": "75460"}
]'''

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(1)

fn read(name str, text str, f Format, keep_text bool) -> Table:
    return switch Table.parse(text, f, keep_text):
        case .table |t| => t
        case .mistake |m| => fail(m.text(name))

fn flat(t &Table) -> Table:
    return switch t.flat():
        case .table |res| => res
        case .collision |key| => fail(collision_text(key))

fn written(t &Table, f Format) -> str:
    return t.text(f) !else |err|:
        fail('Cannot write TOON: %{err}')

fn demo():
    t := read('sample', Sample, .json, false)
    for {Format.csv, .tsv, .jsonl, .toon} |f|:
        print('-- %{f}')
        print(if (f.holds_text()) written(&flat(&t), f) else written(&t, f))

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
    from := Format.parse(args.get('from') ?else ext) ?else fail('Give the format of %{name} with `-from=`: %{FormatNames}.')
    to := Format.parse(args.get('to') ?else 'json') ?else fail('`-to=` takes %{FormatNames}.')
    text := (if (files.len() == 1) os.read_file(name) else os.read_stdin()) !else |err|:
        fail('%{name}: %{err}')

    t := read(name, text, from, args.contains('text'))
    if to.holds_text() or args.contains('cols'):
        t = flat(&t)
    if args.get('cols') |names|:
        cols := names.split(',')
        if t.missing(cols) |col|:
            fail(t.no_column(col))
        t = t.pick(cols)
    os.stdout().write_all(written(&t, to))!
