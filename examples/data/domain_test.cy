-- Tests of the domain rules of this directory. The logs and tables are a few lines of text.
use col_stats './col_stats.cy'
use csv
use csv_check './csv_check.cy'
use json
use log_stats './log_stats.cy'
use regex
use table_convert './table_convert.cy'
use table_join './table_join.cy'
use test

pattern := regex.compile(log_stats.LinePattern)!

fn request(pattern &regex.Regex, path str, status int, took str) -> log_stats.Request:
    line := '10.0.0.1 - - [21/Dec/2026:09:00:00 +0000] "GET %{path} HTTP/1.1" %{status} 100 "-" "curl"%{took}'
    return log_stats.Request.parse(pattern, line) ?else panic('not a request')

-- The query is not part of the path, and the time is there only when the log keeps it.
r := request(&pattern, '/a?q=1', 200, ' 0.5')
test.eq('/a', r.path)
test.eq(0.5, r.took.?)
test.eq(true, request(&pattern, '/a', 200, '').took == none)
test.eq(true, log_stats.Request.parse(&pattern, 'hello') == none)

test.eq(true, request(&pattern, '/', 502, '').has_status('5'))
test.eq(false, request(&pattern, '/', 400, '').has_status('404'))

-- The busiest group comes first, and a tie goes by name.
traffic := log_stats.Traffic{by: .path}
for {'/b', '/a', '/c', '/c'} |path|:
    traffic.add(&request(&pattern, path, 500, ''))
groups := traffic.busiest()
test.eq('/c /a /b', '%{groups[0].name} %{groups[1].name} %{groups[2].name}')
test.eq(2, groups[0].errors)
test.eq(4, traffic.hours[9])

test.eq(2.0, log_stats.percentile({1, 2, 3, 4}, 0.5))
test.eq(4.0, log_stats.percentile({1, 2, 3, 4}, 0.95))

-- csv_check: a schema is read into checks, or refused.

fn read_schema(text str) -> csv_check.Schema:
    return switch csv_check.Schema.parse(text):
        case .schema |s| => s
        case .mistake |m| => panic(m.text('schema'))

fn schema_mistake(text str) -> str:
    return switch csv_check.Schema.parse(text):
        case .schema => 'none'
        case .mistake |m| => m.text('s')

-- The places and sentences of what is wrong with the table in `text`.
fn problems(schema &csv_check.Schema, text str) -> str:
    var diag csv.Diag = {}
    rows := csv_check.read_rows(text, &&diag) !else panic(diag.msg)
    lines := []str{}
    for schema.check(rows) |p|:
        lines += '%{p.line}: %{p.entry().text()}'
    return lines.join('\n')

test.eq('s: the column `a` has `min` above `max`.', schema_mistake('[[columns]]\nname = "a"\nkind = "int"\nmin = 2\nmax = 1\n'))
test.eq('s: the column `a` has `min` or `max`, which are for the kinds int and float.', schema_mistake('[[columns]]\nname = "a"\nmin = 1\n'))

-- An empty cell is only at fault in a required column, and a value may come once in a unique one.
id := csv_check.Column{name: 'id', kind: .int({min: 1, max: none}), required: true, unique: true, pattern: none, one_of: {}}
test.eq(true, id.fault('') == .empty)
test.eq(true, id.fault('x') == .not_int)
test.eq(true, id.fault('0') == .below(1))
test.eq(true, id.fault('1') == none)
ids := read_schema('extra_columns = true\n[[columns]]\nname = "id"\nkind = "int"\nunique = true\n')
test.eq('4: id: "1" is also on line 2, and the column is unique', problems(&ids, 'id,b\n1,x\n2,x\n1,x\n'))

-- The list and the pattern apply to a number too.
sizes := read_schema('[[columns]]\nname = "size"\nkind = "int"\none_of = ["1", "20"]\npattern = "^[0-9]$"\n')
test.eq('3: size: "7" is not one of 1, 20\n4: size: "20" does not match `^[0-9]$`', problems(&sizes, 'size\n1\n7\n20\n'))

-- A blank line is an empty cell between the rows of one column, and nothing around them.
notes := read_schema('[[columns]]\nname = "note"\nrequired = true\n')
test.eq('4: note: empty, but the column is required', problems(&notes, '\nnote\na\n\nb\n\n'))

-- col_stats: what is not known is none.
summary := col_stats.Sample{values: {4, 1, 3, 2}, missing: 1}.describe()
test.eq(2.5, summary.stats.?.median)
test.eq(1.75, summary.stats.?.q1)
test.eq(true, col_stats.Sample{values: {5}}.describe().stats.?.sd == none)
test.eq(true, col_stats.Sample{missing: 2}.describe().stats == none)
test.eq(true, col_stats.number('1_000') == none)
test.eq(true, col_stats.number('inf') == none)
fares := switch col_stats.Table.parse('city,fare,note\nb,1,\na,,\nb,3,\n', false):
    case .table |t| => t
    case .mistake |m| => panic(m.text('fares'))
test.eq('{1}', '%{fares.number_cols()}')
test.eq('a b', '%{fares.groups(0)[0].key} %{fares.groups(0)[1].key}')

-- The last bin takes the greatest value, and values that are all the same make one bin.
test.eq('{2, 3}', '%{col_stats.histogram({0, 1, 2, 3, 4}, 2).counts}')
test.eq('{3}', '%{col_stats.histogram({7, 7, 7}, 5).counts}')
test.eq(4.0, col_stats.histogram({-3e20, 1, 2, 3, 4}, 3).edges[3])

-- table_join: sums are exact, and a sum that is not is refused.
sum := table_join.Sum{}
for {'0.10', '0.2', '', '-1'} |cell|:
    sum.add(cell)!
test.eq('-0.70', sum.total.text())
test.eq(3, sum.n)
test.eq(true, table_join.Sum{}.average() == none)
fn sum_error(sum &&table_join.Sum, cell str) -> str:
    sum.add(cell) !else |err| return '%{err}'
    return 'none'
test.eq('error.NotANumber', sum_error(&&sum, '1e3'))
test.eq('error.TooBig', sum_error(&&sum, '9223372036854775807'))

-- An empty key matches nothing, and a name that both tables have gets the name of its table.
fn read_table(name str, text str) -> table_join.Table:
    return switch table_join.Table.parse(name, text):
        case .table |t| => t
        case .mistake |m| => panic(m.text(name))
left := read_table('a', 'k,v\n1,x\n,y\n')
right := read_table('b', 'id,v\n1,z\n,w\n')
k, key := left.column('k').?, right.column('id').?
test.eq('k,v,b.v\n1,x,z\n', table_join.join(&left, k, &right, key, .drop).csv())
test.eq('k,v,b.v\n1,x,z\n,y,\n', table_join.join(&left, k, &right, key, .keep).csv())
test.eq(true, left.column('id') == none)

-- table_convert: a cell becomes a value only when JSON writes that value the same way.
test.eq(true, table_convert.cell_value('7') == json.Value.int(7))
test.eq(true, table_convert.cell_value('007') == json.Value.str('007'))
test.eq(true, table_convert.cell_value('1.50') == json.Value.str('1.50'))
test.eq(true, table_convert.cell_value('') == .null)

fn flat_text(text str) -> str:
    table := switch table_convert.Table.parse(text, .json, false):
        case .table |t| => t
        case .mistake |m| => return m.text('t')
    return switch table.flat():
        case .table |t| => t.text(.csv) !else panic('unreachable')
        case .collision |key| => 'twice: ' + key
test.eq('a.b,a.c\n1,\n,2\n', flat_text('[{"a": {"b": 1}}, {"a": {"c": 2}}]'))
test.eq('twice: a.b', flat_text('[{"a": {"b": 1}, "a.b": 2}]'))
test.eq('t: row 2 is not an object but number.', flat_text('[{}, 2]'))
