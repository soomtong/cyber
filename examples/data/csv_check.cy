-- Checks a CSV table against a schema written in TOML, and lists each cell that breaks it. The domain version of
-- `examples/csv_check.cy`: the schema file is read into a `Schema` that has no mistakes left, so a check cannot meet a
-- bound on a date, and what is wrong with a cell is a `Fault` before it is a sentence.
--   cyber examples/data/csv_check.cy users.schema.toml users.csv
--   cyber examples/data/csv_check.cy -max=10 users.schema.toml users.csv
--   cyber examples/data/csv_check.cy -json users.schema.toml users.csv | cyber examples/json_query.cy -r '.column'
--   cyber examples/data/csv_check.cy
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

-- Domain

-- What a cell holds, with the checks that only make sense for it.
type Kind enum:
    -- The most code points, if there is a limit.
    case text ?int
    case int Bounds
    case float Bounds
    case bool
    case date

-- In a `Schema` they are finite and in order.
type Bounds:
    min ?float
    max ?float

type Column:
    name str
    kind Kind
    required bool
    unique bool
    pattern ?regex.Regex
    -- The values that are allowed. Empty for any.
    one_of []str

-- Private: only `Schema.parse` makes one, and it turns away names that repeat and checks that make no sense.
type Schema:
    -extra_columns bool
    -columns []Column

fn (&Schema) has(name str) -> bool:
    return self.columns.any(|c| c.name == name)

-- What is wrong with a cell.
type Fault enum:
    case empty
    case not_int
    case not_float
    case not_finite
    case below float
    case above float
    case not_bool
    case not_date
    -- The most code points that it can have.
    case too_long int
    -- The pattern that it does not match.
    case no_match str
    -- The values that it can have.
    case not_listed []str
    -- The line that has the same value in a unique column.
    case repeated int

-- The first fault of a cell on its own. An empty cell is only at fault when the column is required.
fn (&Column) fault(text str) -> ?Fault:
    if text == '':
        return if (self.required) ?Fault(.empty) else none
    if self.kind.fault(text) |f|:
        return f
    if self.pattern |re|:
        if !re.is_match(text):
            return .no_match(re.pattern())
    if self.one_of.len() > 0 and !self.one_of.contains(text):
        return .not_listed(self.one_of)
    return none

fn (&Kind) fault(text str) -> ?Fault:
    switch self.*:
        case .text |limit|:
            most := limit ?else return none
            return if (text.count() > most) ?Fault(.too_long(most)) else none
        case .int |bounds|:
            n := int.parse(text) !else return .not_int
            return bounds.fault(float(n))
        case .float |bounds|:
            -- `float.parse` reads `inf` and `nan` too.
            x := float.parse(text) !else return .not_float
            return if (math.is_finite(x)) bounds.fault(x) else .not_finite
        case .bool:
            return if (text == 'true' or text == 'false') none else ?Fault(.not_bool)
        case .date:
            _ = time.parse_date(text) !else return .not_date
            return none

fn (&Bounds) fault(x float) -> ?Fault:
    if self.min |lo|:
        if x < lo: return .below(lo)
    if self.max |hi|:
        if x > hi: return .above(hi)
    return none

-- A place in the table that breaks the schema. `line` is where the row starts in the file, and `row` counts the rows
-- from 1 for the header, without the blank lines that were skipped.
type Problem:
    line int
    row int
    what Complaint

type Complaint enum:
    -- There is not even a header.
    case no_header
    -- These name a column of the header or of the schema.
    case missing_column str
    case repeated_column str
    case unknown_column str
    -- The place of the column in the header, from 1.
    case unnamed_column int
    case uneven Uneven
    case bad_cell BadCell

-- A row with another number of cells than the header.
type Uneven(cells int, header int)
type BadCell(column str, text str, fault Fault)

fn (&Schema) check(rows []csv.Row) -> []Problem:
    if rows.len() == 0:
        return {{line: 1, row: 1, what: .no_header}}
    header := rows[0].fields
    res := []Problem{}
    for self.check_header(header) |what|:
        res += Problem{line: rows[0].line, row: 1, what: what}

    -- The line where each value of a unique column was first seen.
    seen := Map[Value, int]{}
    for rows[1..] |i, row|:
        if row.fields.len() != header.len():
            res += Problem{line: row.line, row: i + 2, what: .uneven({row.fields.len(), header.len()})}
            continue
        for self.columns |col|:
            text := row.fields[header.index(col.name) ?else continue]
            fault := col.fault(text)
            if fault == none and col.unique and text != '':
                first := seen.get_or_put(Value{col.name, text}, row.line).*
                if first != row.line:
                    fault = .repeated(first)
            if fault |f|:
                res += Problem{line: row.line, row: i + 2, what: .bad_cell({col.name, text, f})}
    return res

-- A value in a column.
type Value(column str, text str)

fn (&Schema) check_header(header []str) -> []Complaint:
    res := []Complaint{}
    for self.columns |col|:
        if !header.contains(col.name):
            res += Complaint.missing_column(col.name)
    for header |i, name|:
        if name == '':
            res += Complaint.unnamed_column(i + 1)
        else header[..i].contains(name):
            res += Complaint.repeated_column(name)
        else !self.extra_columns and !self.has(name):
            res += Complaint.unknown_column(name)
    return res

-- Reading

-- The schema as its file writes it.
type SchemaSpec:
    extra_columns bool = false
    columns []ColumnSpec = {}

type ColumnSpec:
    name str
    kind str = 'str'
    required bool = false
    unique bool = false
    min ?float
    max ?float
    max_len ?int
    pattern ?str
    one_of []str = {}

type SchemaRead enum:
    case schema Schema
    case mistake SchemaMistake

type SchemaMistake enum:
    case bad_toml BadToml
    case unknown_keys []str
    case no_columns
    case unnamed_column
    case repeated_column str
    case bad_column BadColumn

-- `at` is the path of a value, or its line.
type BadToml(at str, why str)
type BadColumn(name str, why ColumnMistake)

type ColumnMistake enum:
    case unknown_kind str
    case bounds_without_number
    case bound_not_finite
    case bound_not_whole
    case min_above_max
    case max_len_without_text
    case max_len_below_0
    case bad_pattern regex.Diag

type ColumnRead enum:
    case column Column
    case mistake ColumnMistake

fn Schema::parse(text str) -> SchemaRead:
    var diag toml.Diag = {}
    spec := toml.decode(SchemaSpec, text, &&diag) !else:
        return .mistake(.bad_toml({if (diag.path != '') diag.path else 'line %{diag.line}', diag.msg}))
    -- A misspelled key would leave a check out without a word.
    if diag.unknown.len() > 0:
        return .mistake(.unknown_keys(diag.unknown))
    if spec.columns.len() == 0:
        return .mistake(.no_columns)
    res := Schema{extra_columns: spec.extra_columns, columns: {}}
    for spec.columns |c|:
        if c.name == '':
            return .mistake(.unnamed_column)
        if res.has(c.name):
            return .mistake(.repeated_column(c.name))
        switch c.column():
            case .column |col|: res.columns += col
            case .mistake |why|: return .mistake(.bad_column({c.name, why}))
    return .schema(res)

fn (&ColumnSpec) column() -> ColumnRead:
    bounds := Bounds{min: self.min, max: self.max}
    kind := switch self.kind:
        case 'str' => Kind.text(self.max_len)
        case 'int' => Kind.int(bounds)
        case 'float' => Kind.float(bounds)
        case 'bool' => Kind.bool
        case 'date' => Kind.date
        else => return .mistake(.unknown_kind(self.kind))
    if self.bounds_mistake() |why|:
        return .mistake(why)
    if self.max_len |n|:
        if self.kind != 'str': return .mistake(.max_len_without_text)
        if n < 0: return .mistake(.max_len_below_0)
    var pattern ?regex.Regex = none
    if self.pattern |p|:
        var diag regex.Diag = {}
        pattern = regex.compile(p, &&diag) !else return .mistake(.bad_pattern(diag))
    return .column({
        name: self.name,
        kind: kind,
        required: self.required,
        unique: self.unique,
        pattern: pattern,
        one_of: self.one_of,
    })

-- 2^53: the integers up to it are exact as a `float`.
const MaxExact = 9007199254740992.0

fn (&ColumnSpec) bounds_mistake() -> ?ColumnMistake:
    if (self.min != none or self.max != none) and self.kind != 'int' and self.kind != 'float':
        return .bounds_without_number
    for {self.min, self.max} |bound|:
        b := bound ?else continue
        if !math.is_finite(b):
            return .bound_not_finite
        -- An `int` from 2^53 up does not convert to a `float` exactly, so the comparison would be off. Below it, a cell
        -- out of range still converts to a value out of range.
        if self.kind == 'int' and (b != math.floor(b) or math.abs(b) >= MaxExact):
            return .bound_not_whole
    lo := self.min ?else return none
    hi := self.max ?else return none
    return if (lo > hi) ?ColumnMistake(.min_above_max) else none

-- The rows of a CSV text. In a table of one column a blank line between the rows is an empty cell. Those before its
-- header and after its last row are skipped, as in a wider table. A row written `""` is a row of one cell in any table.
fn read_rows(text str, diag &&csv.Diag) -> csv.Error![]csv.Row:
    rows := csv.parse_rows(text, diag)!
    if rows.len() == 0 or rows[0].fields.len() != 1:
        return rows
    first, last := rows[0].line, rows.last().line
    res := []csv.Row{}
    for csv.parse_rows(text, {keep_blank: true}, diag)! |row|:
        if row.line >= first and row.line <= last:
            res += row
    return res

-- Words

fn (&SchemaMistake) text(file str) -> str:
    return switch self.*:
        case .bad_toml |m| => '%{file}: %{m.at}: %{m.why}'
        case .unknown_keys |keys| => '%{file}: unknown keys: %{keys.join(', ')}'
        case .no_columns => '%{file}: no `[[columns]]`.'
        case .unnamed_column => '%{file}: a column has an empty name.'
        case .repeated_column |name| => '%{file}: the column `%{name}` is there twice.'
        case .bad_column |m| => '%{file}: the column `%{m.name}` has %{m.why.text()}'

fn (&ColumnMistake) text() -> str:
    return switch self.*:
        case .unknown_kind |kind| => 'the kind `%{kind}`. Kinds: str, int, float, bool, date.'
        case .bounds_without_number => '`min` or `max`, which are for the kinds int and float.'
        case .bound_not_finite => 'a bound that is not a finite number.'
        case .bound_not_whole => 'a bound that is not a whole number from -(2^53 - 1) to 2^53 - 1.'
        case .min_above_max => '`min` above `max`.'
        case .max_len_without_text => '`max_len`, which is for the kind str.'
        case .max_len_below_0 => 'a `max_len` below 0.'
        case .bad_pattern |diag| => 'a pattern that does not compile at byte %{diag.pos}: %{diag.msg}'

fn (&Fault) text() -> str:
    return switch self.*:
        case .empty => 'empty, but the column is required'
        case .not_int => 'is not a whole number'
        case .not_float => 'is not a number'
        case .not_finite => 'is not a finite number'
        case .below |lo| => 'is below the minimum %{bound_text(lo)}'
        case .above |hi| => 'is above the maximum %{bound_text(hi)}'
        case .not_bool => 'is not `true` or `false`'
        case .not_date => 'is not a date such as 2026-12-26'
        case .too_long |most| => 'is longer than %{count(most, 'code point')}'
        case .no_match |pattern| => 'does not match `%{pattern}`'
        case .not_listed |values| => 'is not one of %{values.join(', ')}'
        case .repeated |line| => 'is also on line %{line}, and the column is unique'

-- A bound as the schema most likely wrote it: `1`, not `1.0`.
fn bound_text(x float) -> str:
    return if (x == math.floor(x) and math.abs(x) <= MaxExact) str(int(x)) else str(x)

fn count(n int, thing str) -> str:
    return if (n == 1) '1 %{thing}' else '%{n} %{thing}s'

-- A problem as `-json` writes it. `column` and `value` are empty where a problem has none.
type Entry:
    line int
    row int
    column str
    value str
    what str

fn (&Problem) entry() -> Entry:
    column, value, what := '', '', ''
    switch self.what:
        case .no_header: what = 'The table is empty: it has no header.'
        case .missing_column |name|: column, what = name, 'The table has no such column.'
        case .repeated_column |name|: column, what = name, 'The header has this column twice.'
        case .unknown_column |name|: column, what = name, 'The schema has no such column.'
        case .unnamed_column |at|: what = 'The header has an empty name in column %{at}.'
        case .uneven |u|: what = 'The row has %{u.cells} cells, the header %{u.header}.'
        case .bad_cell |c|: column, value, what = c.column, c.text, c.fault.text()
    return {line: self.line, row: self.row, column: column, value: value, what: what}

fn (&Entry) text() -> str:
    if self.column == '':
        return self.what
    if self.row == 1:
        return 'header: `%{self.column}`: %{self.what}'
    if self.value == '':
        return '%{self.column}: %{self.what}'
    -- In quotes as JSON writes a string, so that a line break or a quote in the cell does not mix with the report.
    return '%{self.column}: %{json.stringify(json.Value.str(self.value))} %{self.what}'

-- At most `most` problems, one on a line.
fn json_lines(problems []Problem, most int) -> str:
    out := []str{}
    for problems[..min(most, problems.len())] |p|:
        out += json.encode(p.entry())
    return out.join('\n')

-- At most `most` problems of the table in `file`, one on a line, and a summary. `rows` counts them without the header.
fn report(file str, problems []Problem, rows int, most int) -> str:
    out := []str{}
    for problems[..min(most, problems.len())] |p|:
        out += '%{file}:%{p.line}: %{p.entry().text()}'
    if problems.len() > most:
        out += '%{file}: ... and %{count(problems.len() - most, 'more problem')}'
    out += '%{file}: %{count(rows, 'row')}, %{summary(problems)}'
    return out.join('\n')

-- `3 problems in the header and 2 rows`, or `no problems`.
fn summary(problems []Problem) -> str:
    if problems.len() == 0:
        return 'no problems'
    bad_rows := Set[int]{}
    for problems |p|:
        if p.row > 1:
            bad_rows.add(p.row)
    places := []str{}
    if problems.any(|p| p.row == 1):
        places += 'the header'
    if bad_rows.size() > 0:
        places += count(bad_rows.size(), 'row')
    return '%{count(problems.len(), 'problem')} in %{places.join(' and ')}'

-- Program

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

fn read_file(name str) -> str:
    return os.read_file(name) !else |err|:
        fail('%{name}: %{err}')

fn main():
    args := os.parse_args({'max', 'json'})
    files := args.rest[1..]
    most := 50
    if args.get('max') |v|:
        most = int.parse(v) !else fail('`-max=%{v}` is not a number.')
        if most < 0:
            fail('`-max=` takes 0 or more.')
    -- Without the line break after `'''`, so that the lines are those of a file that starts with the header.
    schema_name, table_name := 'schema', 'users.csv'
    schema_text, table_text := DemoSchema, DemoTable[1..]
    if files.len() > 0:
        if files.len() != 2:
            fail('Give the schema file and the CSV file.')
        schema_name, table_name = files[0], files[1]
        schema_text = read_file(schema_name)
        table_text = read_file(table_name)

    schema := switch Schema.parse(schema_text):
        case .schema |s| => s
        case .mistake |m| => fail(m.text(schema_name))
    var diag csv.Diag = {}
    rows := read_rows(table_text, &&diag) !else fail('%{table_name}:%{diag.line}: %{diag.msg}')
    problems := schema.check(rows)
    text := if (args.contains('json')) json_lines(problems, most) else report(table_name, problems, max(rows.len() - 1, 0), most)
    if text != '':
        print(text)
    -- The demo shows problems on purpose.
    if files.len() > 0 and problems.len() > 0:
        os.exit(1)
