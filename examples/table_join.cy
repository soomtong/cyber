-- Joins two CSV tables on a column and sums up the rows by group, as `JOIN` and `GROUP BY` of SQL do:
--   cyber examples/table_join.cy -on=customer:id orders.csv customers.csv
--   cyber examples/table_join.cy -on=customer:id -by=country,plan -sum=amount orders.csv customers.csv
--   cyber examples/table_join.cy -on=id -left orders.csv refunds.csv
--   cyber examples/table_join.cy
-- `-on=a:b` matches the column `a` of the first table with `b` of the second, and `-on=id` is for the same name in
-- both. Rows without a match are left out, or kept with empty cells with `-left`. Without `-by=` the joined rows are the
-- result. With it there is a row for each group with the number of rows and, for each column of `-sum=`, the sum and
-- the average. Sums are exact: `0.10` and `0.20` are `0.30`. Without files it joins two small tables of its own.
use csv
use os
use path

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

type Table:
    name str
    cols []str
    rows [][]str

fn parse_table(name str, text str) -> Table:
    var diag csv.Diag = {}
    lines := csv.parse(text, &&diag) !else fail('%{name}:%{diag.line}: %{diag.msg}')
    if lines.len() == 0:
        fail('%{name} is empty.')
    for lines[1..] |i, line|:
        if line.len() != lines[0].len():
            fail('%{name}: row %{i + 1} has %{line.len()} fields, the header has %{lines[0].len()}.')
    return {name: name, cols: lines[0], rows: lines[1..]}

fn read_table(file str) -> Table:
    text := os.read_file(file) !else |err|:
        fail('%{file}: %{err}')
    return parse_table(path.stem(file), text)

fn (&Table) col(name str) -> int:
    return self.cols.index(name) ?else fail('%{self.name} has no column `%{name}`. Columns: %{self.cols.join(', ')}')

-- The rows of `a` with those of `b` whose column `b_col` has the same text as `a_col`. A hash join: `b` is put into a map
-- by its key, so each row of `a` finds its matches at once. An empty key matches nothing, as `NULL` in SQL.
fn join(a &Table, a_col str, b &Table, b_col str, keep_left bool) -> Table:
    a_key := a.col(a_col)
    b_key := b.col(b_col)
    matches := Map[str, []int]{}
    for b.rows |i, row|:
        if row[b_key] == '':
            continue
        matches.get_or_put(row[b_key], {}).append(i)

    -- The key of `b` is left out: it is the same as that of `a`. A name that both have gets the name of its table.
    res := Table{name: 'the joined table', cols: a.cols, rows: {}}
    for b.cols |i, name|:
        if i == b_key:
            continue
        col := name
        while res.cols.contains(col):
            col = '%{b.name}.%{col}'
        res.cols += col

    empty := []str(b.cols.len() - 1, '')
    for a.rows |row|:
        found := matches.get(row[a_key]) ?else {}
        for found |i|:
            res.rows += row + without(b.rows[i], b_key)
        if found.len() == 0 and keep_left:
            res.rows += row + empty
    return res

fn without(row []str, at int) -> []str:
    return row[..at] + row[at + 1..]

-- A decimal number as `units` of 10^-`places`: 12.50 is 1250 units with 2 places. `places` is at most 18, the zeros
-- that an `int` has room for.
type Decimal:
    with Display
    units  int = 0
    places int = 0

fn parse_decimal(text str) -> ?Decimal:
    parts := text.split_once('.') ?else {before: text, after: ''}
    units := int.parse(parts.before + parts.after) !else return none
    if parts.after.len() > 18: return none
    return Decimal{units: units, places: parts.after.len()}

-- `none` when an `int` has no room for the units.
fn (&Decimal) scaled(places int) -> ?int:
    return self.units.checked_mul(10 ** (places - self.places))

fn (&Decimal) add(o Decimal) -> ?Decimal:
    places := max(self.places, o.places)
    a := self.scaled(places) ?else return none
    b := o.scaled(places) ?else return none
    units := a.checked_add(b) ?else return none
    return Decimal{units: units, places: places}

fn (&Decimal) text() -> str:
    if self.places == 0:
        return str(self.units)
    digits := str(self.units).replace('-', '').pad_left(self.places + 1, '0')
    point := digits.len() - self.places
    return '%{if (self.units < 0) '-' else ''}%{digits[..point]}.%{digits[point..]}'

fn (&Decimal) float() -> float:
    return float(self.units) / float(10 ** self.places)

type Group:
    key  []str
    n    int = 0
    sums []Decimal
    -- How many cells each sum has: an empty cell does not count for the average.
    counts []int

fn group_by(t &Table, by []str, sum []str) -> Table:
    by_at := []int{}
    for by |name|:
        by_at += t.col(name)
    sum_at := []int{}
    for sum |name|:
        sum_at += t.col(name)

    groups := []Group{}
    -- The place of each group in `groups`, which keeps them in the order in which they came. The key is the row of the
    -- group as CSV, so that the cells `a,b` and `c` make another key than `a` and `b,c`.
    places := Map[str, int]{}
    for t.rows |row|:
        key := []str{}
        for by_at |i|:
            key += row[i]
        at := places.get_or_put(csv.format_row(key), groups.len()).*
        if at == groups.len():
            groups += Group{key: key, sums: []Decimal(sum.len(), {}), counts: []int(sum.len(), 0)}
        g := &groups[at]
        g.n += 1
        for sum_at |j, i|:
            if row[i] == '':
                continue
            n := parse_decimal(row[i]) ?else fail('`%{row[i]}` in the column `%{sum[j]}` is not a decimal number of 64 bits.')
            g.sums[j] = g.sums[j].add(n) ?else fail('The sum of the column `%{sum[j]}` does not fit in 64 bits.')
            g.counts[j] += 1

    res := Table{name: 'the groups', cols: by + {'rows'}, rows: {}}
    for sum |name|:
        res.cols += {'sum(%{name})', 'avg(%{name})'}
    for groups |g|:
        row := g.key + {str(g.n)}
        for g.sums |j, s|:
            avg := if (g.counts[j] == 0) '' else (s.float() / float(g.counts[j])).fmt({places: s.places + 2})
            row += {if (g.counts[j] == 0) '' else str(s), avg}
        res.rows += row
    return res

fn (&Table) csv() -> str:
    return csv.format([][]str{self.cols} + self.rows)

fn demo():
    orders := parse_table('orders', Orders)
    customers := parse_table('customers', Customers)
    joined := join(&orders, 'customer', &customers, 'id', true)
    print(joined.csv())
    print(group_by(&joined, {'country'}, {'amount'}).csv())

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

    a := read_table(files[0])
    b := read_table(files[1])
    res := join(&a, keys.before, &b, keys.after, args.contains('left'))
    if args.get('by') |by|:
        sum := []str{}
        if args.get('sum') |cols|:
            sum = cols.split(',')
        res = group_by(&res, by.split(','), sum)
    os.stdout().write_all(res.csv())!
