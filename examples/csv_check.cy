-- Checks a CSV table against a schema written in TOML, and lists each cell that breaks it:
--   cyber examples/csv_check.cy users.schema.toml users.csv
--   cyber examples/csv_check.cy -max=10 users.schema.toml users.csv
--   cyber examples/csv_check.cy -json users.schema.toml users.csv | cyber examples/json_query.cy -r '.column'
--   cyber examples/csv_check.cy
-- The schema lists the columns in `[[columns]]` tables. Each has a `name` and can have a `kind` (`str`, `int`, `float`,
-- `bool` for `true` and `false`, or `date` as `2026-12-26`, `str` by default), `required = true` for a cell that must
-- not be empty, `unique = true`, which compares the text of the cells, `min` and `max` for a number, `max_len` for the
-- code points of a string, a `pattern` (a regular expression that must match somewhere in the cell, so anchor it with
-- `^` and `$`) and `one_of = [...]`. `pattern` and `one_of` apply to any kind. The table must have every column of the
-- schema, and others only with `extra_columns = true` at the top. A mistake in the schema is reported before the table
-- is read. Each problem names the line where its row starts, as an editor shows it (`users.csv:4: ...`), even past a
-- cell with a line break. A blank line is skipped, but between the rows of a table of one column it is an empty cell.
-- The problems are printed one on a line, or as JSON Lines with `-json`, and at most `-max=` of them (50 by default).
-- The exit status is 0 for a table without problems, 1 with problems and 2 on trouble. Without files it checks a small
-- table of its own, and exits with 0.
use csv
use json
use math
use os
use regex
use time
use toml

const DemoSchema = ```
[[columns]]
name = "id"
kind = "int"
required = true
unique = true
min = 1

[[columns]]
name = "email"
required = true
unique = true
pattern = '^[^@\s]+@[^@\s]+\.[a-z]+$'

[[columns]]
name = "age"
kind = "int"
min = 0
max = 150

[[columns]]
name = "plan"
one_of = ["free", "pro", "team"]

[[columns]]
name = "joined"
kind = "date"
```

const DemoTable = '''
id,email,age,plan,joined
1,ada@example.com,36,pro,2024-03-01
2,grace@example,85,team,2024-02-30
3,linus@example.org,-4,enterprise,2025-01-15
3,ada@example.com,,free,
,bob@example.net,forty,free,2025-06-01
'''

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(2)

-- A column as the schema file writes it.
type ColumnSpec:
    name     str
    kind     str = 'str'
    required bool = false
    unique   bool = false
    min      ?float
    max      ?float
    max_len  ?int
    pattern  ?str
    one_of   []str = {}

type SchemaSpec:
    extra_columns bool = false
    columns       []ColumnSpec = {}

type Kind enum:
    case str
    case int
    case float
    case bool
    case date

-- A column with its checks made ready: the kind known, the pattern compiled and the bounds finite and in order. A
-- schema that reads into these types has no mistakes left for the check to meet.
type Column:
    name     str
    kind     Kind
    required bool
    unique   bool
    min      ?float
    max      ?float
    max_len  ?int
    pattern  ?regex.Regex
    one_of   []str

type Schema:
    extra_columns bool
    columns       []Column
    -- The names of the columns, in their order.
    names         []str

-- 2^53: the integers up to it are exact as a `float`.
const MaxExact = 9007199254740992.0

fn read_schema(name str, text str) -> Schema:
    var diag toml.Diag = {}
    spec := toml.decode(SchemaSpec, text, &&diag) !else:
        where := if (diag.path != '') diag.path else 'line %{diag.line}'
        fail('%{name}: %{where}: %{diag.msg}')
    -- A misspelled key would leave a check out without a word.
    if diag.unknown.len() > 0:
        fail('%{name}: unknown keys: %{diag.unknown.join(', ')}')
    if spec.columns.len() == 0:
        fail('%{name}: no `[[columns]]`.')
    res := Schema{extra_columns: spec.extra_columns, columns: {}, names: {}}
    for spec.columns |c|:
        if c.name == '':
            fail('%{name}: a column has an empty name.')
        if res.names.contains(c.name):
            fail('%{name}: the column `%{c.name}` is there twice.')
        res.columns += column(name, c)
        res.names += c.name
    return res

fn column(file str, spec ColumnSpec) -> Column:
    where := '%{file}: the column `%{spec.name}`'
    kind := switch spec.kind:
        case 'str'   => Kind.str
        case 'int'   => Kind.int
        case 'float' => Kind.float
        case 'bool'  => Kind.bool
        case 'date'  => Kind.date
        else         => fail('%{where} has the kind `%{spec.kind}`. Kinds: str, int, float, bool, date.')
    is_number := kind == .int or kind == .float
    if (spec.min != none or spec.max != none) and !is_number:
        fail('%{where} has `min` or `max`, which are for the kinds int and float.')
    for {spec.min, spec.max} |bound|:
        b := bound ?else continue
        if !math.is_finite(b):
            fail('%{where} has a bound that is not a finite number.')
        -- An `int` from 2^53 up does not convert to a `float` exactly, so the comparison would be off. Below it, a cell
        -- out of range still converts to a value out of range.
        if kind == .int and (b != math.floor(b) or math.abs(b) >= MaxExact):
            fail('%{where} has a bound that is not a whole number from -(2^53 - 1) to 2^53 - 1.')
    if spec.min |lo|:
        if spec.max |hi|:
            if lo > hi:
                fail('%{where} has `min` above `max`.')
    if spec.max_len |n|:
        if kind != .str:
            fail('%{where} has `max_len`, which is for the kind str.')
        if n < 0:
            fail('%{where} has a `max_len` below 0.')
    var pattern ?regex.Regex = none
    if spec.pattern |p|:
        var diag regex.Diag = {}
        pattern = regex.compile(p, &&diag) !else:
            fail('%{where} has a pattern that does not compile at byte %{diag.pos}: %{diag.msg}')
    return Column{
        name: spec.name,
        kind: kind,
        required: spec.required,
        unique: spec.unique,
        min: spec.min,
        max: spec.max,
        max_len: spec.max_len,
        pattern: pattern,
        one_of: spec.one_of,
    }

-- A cell, or the header, that breaks the schema. `line` is where the row starts in the file, and `row` counts the rows
-- from 1 for the header, without the blank lines that were skipped.
type Problem:
    line   int
    row    int
    column str
    value  str
    what   str

-- What is wrong with the text of a cell, or `none`.
fn check_cell(col &Column, text str) -> ?str:
    if text == '':
        return if (col.required) 'empty, but the column is required' else none
    switch col.kind:
        case .int:
            n := int.parse(text) !else return 'is not a whole number'
            if check_range(col, float(n)) |what|:
                return what
        case .float:
            -- `float.parse` reads `inf` and `nan` too.
            f := float.parse(text) !else return 'is not a number'
            if !math.is_finite(f):
                return 'is not a finite number'
            if check_range(col, f) |what|:
                return what
        case .bool:
            if text != 'true' and text != 'false':
                return 'is not `true` or `false`'
        case .date:
            _ = time.parse_date(text) !else return 'is not a date such as 2026-12-26'
        case .str:
            if col.max_len |n|:
                if text.count() > n:
                    return 'is longer than %{count(n, 'code point')}'
    if col.pattern |re|:
        if !re.is_match(text):
            return 'does not match `%{re.pattern()}`'
    if col.one_of.len() > 0 and !col.one_of.contains(text):
        return 'is not one of %{col.one_of.join(', ')}'
    return none

fn check_range(col &Column, n float) -> ?str:
    if col.min |lo|:
        if n < lo:
            return 'is below the minimum %{show_bound(lo)}'
    if col.max |hi|:
        if n > hi:
            return 'is above the maximum %{show_bound(hi)}'
    return none

-- A bound as the schema most likely wrote it: `1`, not `1.0`.
fn show_bound(n float) -> str:
    if n == math.floor(n) and math.abs(n) <= MaxExact:
        return str(int(n))
    return str(n)

-- A table of one column read again with `keep_blank`, since a blank line in it is an empty cell. `rows` is the table
-- read without it: the blank lines before its header and after its last row are skipped, as in a wider table. A row
-- written `""` is a row of one cell in any table.
fn one_column(text str, rows []csv.Row) -> []csv.Row:
    -- The text was read once without `keep_blank`, and reading blank lines too cannot fail.
    kept := csv.parse_rows(text, {keep_blank: true}) !else panic('unreachable')
    first, last := rows[0].line, rows[rows.len() - 1].line
    res := []csv.Row{}
    for kept |row|:
        if row.line >= first and row.line <= last:
            res += row
    return res

fn check_table(schema &Schema, rows []csv.Row) -> []Problem:
    res := []Problem{}
    if rows.len() == 0:
        res += Problem{line: 1, row: 1, column: '', value: '', what: 'The table is empty: it has no header.'}
        return res
    header := rows[0].fields
    head_line := rows[0].line
    -- The place of each column of the schema in the table, `none` when the table does not have it.
    places := []?int{}
    for schema.names |name|:
        at := header.index(name)
        if at == none:
            res += Problem{line: head_line, row: 1, column: name, value: '', what: 'The table has no such column.'}
        places += at
    for header |i, name|:
        if name == '':
            res += Problem{line: head_line, row: 1, column: '', value: '', what: 'The header has an empty name in column %{i + 1}.'}
        else header[..i].contains(name):
            res += Problem{line: head_line, row: 1, column: name, value: '', what: 'The header has this column twice.'}
        else !schema.extra_columns and !schema.names.contains(name):
            res += Problem{line: head_line, row: 1, column: name, value: '', what: 'The schema has no such column.'}

    -- The line where each value of a unique column was first seen, by the place of the column and the value.
    seen := Map[str, int]{}
    for rows[1..] |r, at_row|:
        row, line, cells := r + 2, at_row.line, at_row.fields
        if cells.len() != header.len():
            res += Problem{line: line, row: row, column: '', value: '', what: 'The row has %{cells.len()} cells, the header %{header.len()}.'}
            continue
        for schema.columns |c, col|:
            at := places[c] ?else continue
            text := cells[at]
            if check_cell(&col, text) |what|:
                res += Problem{line: line, row: row, column: col.name, value: text, what: what}
                continue
            if col.unique and text != '':
                first := seen.get_or_put('%{c} %{text}', line).*
                if first != line:
                    res += Problem{line: line, row: row, column: col.name, value: text, what: 'is also on line %{first}, and the column is unique'}
    return res

fn (&Problem) text() -> str:
    if self.column == '':
        return self.what
    if self.row == 1:
        return 'header: `%{self.column}`: %{self.what}'
    if self.value == '':
        return '%{self.column}: %{self.what}'
    -- In quotes as JSON writes a string, so that a line break or a quote in the cell does not mix with the report.
    return '%{self.column}: %{json.stringify(json.Value.str(self.value))} %{self.what}'

fn report(name str, problems []Problem, rows, most int, as_json bool) -> str:
    out := []str{}
    for problems[..min(most, problems.len())] |p|:
        out += if (as_json) json.encode(p) else '%{name}:%{p.line}: %{p.text()}'
    if as_json:
        return out.join('\n')
    if problems.len() > most:
        out += '%{name}: ... and %{count(problems.len() - most, 'more problem')}'
    out += '%{name}: %{count(rows, 'row')}, %{summary(problems)}'
    return out.join('\n')

-- `3 problems in the header and 2 rows`, or `no problems`.
fn summary(problems []Problem) -> str:
    if problems.len() == 0:
        return 'no problems'
    in_header := false
    bad_rows := Map[int, bool]{}
    for problems |p|:
        if p.row == 1:
            in_header = true
        else:
            bad_rows[p.row] = true
    places := []str{}
    if in_header:
        places += 'the header'
    if bad_rows.size() > 0:
        places += count(bad_rows.size(), 'row')
    return '%{count(problems.len(), 'problem')} in %{places.join(' and ')}'

-- The schema and the table to check: the files, or the demo.
type Input:
    schema     Schema
    table_name str
    table_text str

fn read_input(files []str) -> Input:
    if files.len() == 0:
        -- Without the line break after `'''`, so that the lines are those of a file that starts with the header.
        return {schema: read_schema('schema', DemoSchema), table_name: 'users.csv', table_text: DemoTable[1..]}
    if files.len() != 2:
        fail('Give the schema file and the CSV file.')
    schema_text := os.read_file(files[0]) !else |err|:
        fail('%{files[0]}: %{err}')
    table_text := os.read_file(files[1]) !else |err|:
        fail('%{files[1]}: %{err}')
    return {schema: read_schema(files[0], schema_text), table_name: files[1], table_text: table_text}

fn count(n int, thing str) -> str:
    return if (n == 1) '1 %{thing}' else '%{n} %{thing}s'

fn main():
    args := os.parse_args({'max', 'json'})
    files := args.rest[1..]
    most := 50
    if args.get('max') |v|:
        most = int.parse(v) !else fail('`-max=%{v}` is not a number.')
        if most < 0:
            fail('`-max=` takes 0 or more.')
    input := read_input(files)
    var diag csv.Diag = {}
    rows := csv.parse_rows(input.table_text, &&diag) !else fail('%{input.table_name}:%{diag.line}: %{diag.msg}')
    if rows.len() > 0 and rows[0].fields.len() == 1:
        rows = one_column(input.table_text, rows)
    problems := check_table(&input.schema, rows)
    text := report(input.table_name, problems, max(rows.len() - 1, 0), most, args.contains('json'))
    if text != '':
        print(text)
    -- The demo shows problems on purpose.
    if files.len() > 0 and problems.len() > 0:
        os.exit(1)
