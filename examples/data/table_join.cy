-- Joins two CSV tables on a column and sums up the rows by group, as `JOIN` and `GROUP BY` of SQL do. The domain version
-- of `examples/table_join.cy`: the columns are looked up first, so `join` works on columns that are there and cannot
-- fail, and a `Sum` that is not exact is refused.
--   cyber examples/data/table_join.cy -on=customer:id orders.csv customers.csv
--   cyber examples/data/table_join.cy -on=customer:id -by=country,plan -sum=amount orders.csv customers.csv
--   cyber examples/data/table_join.cy -on=id -left orders.csv refunds.csv
--   cyber examples/data/table_join.cy
-- `-on=a:b` matches the column `a` of the first table with `b` of the second, and `-on=id` is for the same name in
-- both. Rows without a match are left out, or kept with empty cells with `-left`. Without `-by=` the joined rows are the
-- result. With it there is a row for each group with the number of rows and, for each column of `-sum=`, the sum and
-- the average. Sums are exact: `0.10` and `0.20` are `0.30`. Without files it joins two small tables of its own.
use csv
use os
use path

-- Domain

-- Every row has a cell for each column. Private: `Table.of` turns away other rows.
type Table:
    -name str
    -cols []str
    -rows [][]str

type TableError error:
    -- There is not even a header.
    case Empty
    -- A row has more or fewer cells than the header.
    case Uneven

fn Table::of(name str, lines [][]str) -> TableError!Table:
    if lines.len() == 0:
        return .Empty
    if first_uneven(lines) != none:
        return .Uneven
    return Table{name: name, cols: lines[0], rows: lines[1..]}

-- The first line that has not as many cells as the header, which is line 0.
fn first_uneven(lines [][]str) -> ?int:
    return lines.index_by(|line| line.len() != lines[0].len())

-- The place of a column in the rows of its table.
type Column(int)

fn (&Table) column(name str) -> ?Column:
    return Column{self.cols.index(name) ?else return none}

-- What becomes of the rows of the first table that match nothing.
type Unmatched enum:
    case drop
    case keep

-- The rows of `a` with those of `b` whose cell in `b_key` has the same text as the one in `a_key`. A hash join: `b` is
-- put into a map by its key, so each row of `a` finds its matches at once. An empty key matches nothing, as `NULL` in
-- SQL.
fn join(a &Table, a_key Column, b &Table, b_key Column, unmatched Unmatched) -> Table:
    matches := Map[str, []int]{}
    for b.rows |i, row|:
        key := row[b_key.0]
        if key != '':
            matches.get_or_put(key, {}).append(i)

    empty := []str(b.cols.len() - 1, '')
    rows := [][]str{}
    for a.rows |row|:
        found := matches.get(row[a_key.0]) ?else {}
        for found |i|:
            rows += row + without(b.rows[i], b_key)
        if found.len() == 0 and unmatched == .keep:
            rows += row + empty
    return Table{name: 'the joined table', cols: joined_cols(a, b, b_key), rows: rows}

-- The key of `b` is left out: it is the same as that of `a`. A name that both have gets the name of its table.
fn joined_cols(a &Table, b &Table, b_key Column) -> []str:
    res := a.cols.clone()
    for without(b.cols, b_key) |name|:
        col := name
        while res.contains(col):
            col = '%{b.name}.%{col}'
        res += col
    return res

fn without(row []str, col Column) -> []str:
    return row[..col.0] + row[col.0 + 1..]

-- A decimal number as `units` of 10^-`places`: 12.50 is 1250 units with 2 places. `places` is at most 18, the zeros
-- that an `int` has room for.
type Decimal:
    -units int = 0
    -places int = 0

const MaxPlaces = 18

-- `none` when an `int` has no room for the units.
fn (&Decimal) scaled(places int) -> ?int:
    return self.units.checked_mul(10 ** (places - self.places))

fn (&Decimal) add(o Decimal) -> ?Decimal:
    places := max(self.places, o.places)
    a := self.scaled(places) ?else return none
    b := o.scaled(places) ?else return none
    units := a.checked_add(b) ?else return none
    return Decimal{units: units, places: places}

fn (&Decimal) float() -> float:
    return float(self.units) / float(10 ** self.places)

-- An empty cell does not count.
type Sum:
    total Decimal = {}
    n int = 0

type SumError error:
    case NotANumber
    -- An `int` has no room for the exact sum.
    case TooBig

fn (&&Sum) add(cell str) -> SumError!void:
    if cell == '':
        return
    n := Decimal.parse(cell) ?else return .NotANumber
    self.total = self.total.add(n) ?else return .TooBig
    self.n += 1

fn (&Sum) average() -> ?float:
    return if (self.n == 0) none else self.total.float() / float(self.n)

type Group:
    key []str
    n int = 0
    sums []Sum

type Grouping enum:
    -- In the order in which the groups came.
    case groups []Group
    case bad_cell BadCell

-- A cell that a sum cannot take.
type BadCell(col Column, text str, why SumError)

fn group_by(t &Table, by []Column, sum []Column) -> Grouping:
    groups := []Group{}
    -- The place of each group in `groups`. The key is the row of the group as CSV, so that the cells `a,b` and `c` make
    -- another key than `a` and `b,c`.
    places := Map[str, int]{}
    for t.rows |row|:
        key := []str{}
        for by |col|:
            key += row[col.0]
        at := places.get_or_put(csv.format_row(key), groups.len()).*
        if at == groups.len():
            groups += Group{key: key, sums: []Sum(sum.len(), {})}
        groups[at].n += 1
        for sum |j, col|:
            groups[at].sums[j].add(row[col.0]) !else |err|:
                return .bad_cell({col, row[col.0], err})
    return .groups(groups)

-- Reading

fn Decimal::parse(text str) -> ?Decimal:
    parts := text.split_once('.') ?else {before: text, after: ''}
    units := int.parse(parts.before + parts.after) !else return none
    if parts.after.len() > MaxPlaces: return none
    return Decimal{units: units, places: parts.after.len()}

type TableRead enum:
    case table Table
    case mistake str

fn read_table(name str, text str) -> TableRead:
    var diag csv.Diag = {}
    lines := csv.parse(text, &&diag) !else return .mistake('%{name}:%{diag.line}: %{diag.msg}')
    table := Table.of(name, lines) !else |err|:
        return .mistake(table_mistake(name, lines, err))
    return .table(table)

-- Words

fn table_mistake(name str, lines [][]str, err TableError) -> str:
    switch err:
        case .Empty: return '%{name} is empty.'
        case .Uneven:
            i := first_uneven(lines).?
            return '%{name}: row %{i} has %{lines[i].len()} fields, the header has %{lines[0].len()}.'

fn (&Table) no_column(name str) -> str:
    return '%{self.name} has no column `%{name}`. Columns: %{self.cols.join(', ')}'

fn (&Table) refusal(bad &BadCell) -> str:
    name := self.cols[bad.col.0]
    return switch bad.why:
        case .NotANumber => '`%{bad.text}` in the column `%{name}` is not a decimal number of 64 bits.'
        case .TooBig => 'The sum of the column `%{name}` does not fit in 64 bits.'

fn (&Decimal) text() -> str:
    if self.places == 0:
        return str(self.units)
    digits := str(self.units).replace('-', '').pad_left(self.places + 1, '0')
    point := digits.len() - self.places
    return '%{if (self.units < 0) '-' else ''}%{digits[..point]}.%{digits[point..]}'

-- The sum and the average, both empty for a sum of nothing.
fn (&Sum) cells() -> []str:
    avg := self.average() ?else return {'', ''}
    return {self.total.text(), avg.fmt({places: self.total.places + 2})}

fn (&Table) csv() -> str:
    return csv.format([][]str{self.cols} + self.rows)

fn (&Table) groups_csv(by []Column, sum []Column, groups []Group) -> str:
    head := []str{}
    for by |col|:
        head += self.cols[col.0]
    head += 'rows'
    for sum |col|:
        head += {'sum(%{self.cols[col.0]})', 'avg(%{self.cols[col.0]})'}
    lines := [][]str{head}
    for groups |g|:
        line := g.key + {str(g.n)}
        for g.sums |s|:
            line += s.cells()
        lines += line
    return csv.format(lines)

-- Program

const Orders = '''
order,customer,amount
1,c1,19.90
2,c2,5.00
3,c1,0.10
4,c3,42.50
5,c9,7.25
6,c2,12.35
'''

const Customers = '''
id,name,country
c1,Ada,UK
c2,Grace,US
c3,"Hopper, Inc.",US
'''

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(1)

fn table_of(name str, text str) -> Table:
    return switch read_table(name, text):
        case .table |t| => t
        case .mistake |why| => fail(why)

fn open_table(file str) -> Table:
    text := os.read_file(file) !else |err|:
        fail('%{file}: %{err}')
    return table_of(path.stem(file), text)

fn column(t &Table, name str) -> Column:
    return t.column(name) ?else fail(t.no_column(name))

fn columns(t &Table, names []str) -> []Column:
    res := []Column{}
    for names |name|:
        res += column(t, name)
    return res

fn grouped(t &Table, by []str, sum []str) -> str:
    by_cols, sum_cols := columns(t, by), columns(t, sum)
    return switch group_by(t, by_cols, sum_cols):
        case .groups |groups| => t.groups_csv(by_cols, sum_cols, groups)
        case .bad_cell |bad| => fail(t.refusal(&bad))

fn demo():
    orders := table_of('orders', Orders)
    customers := table_of('customers', Customers)
    joined := join(&orders, column(&orders, 'customer'), &customers, column(&customers, 'id'), .keep)
    print(joined.csv())
    print(grouped(&joined, {'country'}, {'amount'}))

fn main() -> !void:
    args := os.parse_args({'on', 'by', 'sum', 'left'})
    files := args.rest[1..]
    if files.len() == 0:
        demo()
        return
    on := args.get('on') ?else ''
    if files.len() != 2 or on == '':
        eprint('Give two files and `-on=column` or `-on=column:column`.')
        os.exit(2)
    keys := on.split_once(':') ?else {before: on, after: on}
    if args.contains('sum') and !args.contains('by'):
        eprint('`-sum=` needs the columns of the groups: `-by=column,...`.')
        os.exit(2)

    a := open_table(files[0])
    b := open_table(files[1])
    unmatched := if (args.contains('left')) Unmatched.keep else .drop
    joined := join(&a, column(&a, keys.before), &b, column(&b, keys.after), unmatched)
    by := args.get('by') ?else:
        os.stdout().write_all(joined.csv())!
        return
    sum := []str{}
    if args.get('sum') |cols|:
        sum = cols.split(',')
    os.stdout().write_all(grouped(&joined, by.split(','), sum))!
