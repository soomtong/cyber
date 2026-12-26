-- Sums up the number columns of a CSV or TSV table, as `datamash` and the `describe` of pandas do. The domain version of
-- `examples/col_stats.cy`: a `Sample` gives a `Summary` or a `Histogram` as numbers, and lining them up or drawing them
-- comes after.
--   cyber examples/data/col_stats.cy trips.csv
--   cyber examples/data/col_stats.cy -cols=distance,fare -by=city trips.csv
--   cyber examples/data/col_stats.cy -hist=fare -bins=12 trips.csv
--   cat data.tsv | cyber examples/data/col_stats.cy -tsv
--   cyber examples/data/col_stats.cy
-- For each column it gives the count of numbers, the cells that are empty or not a number, the mean, the standard
-- deviation of a sample, the least value, the quartiles and the greatest value. Without `-cols=` it takes each column
-- whose cells are all numbers or empty. `-by=` gives the same for each value of a column, and `-hist=` draws a
-- histogram of one column in `-bins=` bins of the same width (by Sturges' rule when left out) as wide as the terminal.
-- The quartiles are interpolated between the two values around them, as in pandas, NumPy, R and `PERCENTILE.INC` of a
-- spreadsheet, not the nearest value of `log_stats.cy`. A cell is a number as a table writes one: `1_000`, `0x10`,
-- `inf` and `nan` are not, and neither is a number above 10^150 in size. The input is a file or stdin, and TSV with
-- `-tsv` or a name that ends in `.tsv`. Without a file and options, and with stdin a terminal, it sums up trips of a
-- pretend taxi company from a seeded `random`.
use csv
use math
use os
use random
use term

-- Domain

-- Every row has a cell for each column. Private: `Table.parse` turns away other rows.
type Table:
    -cols []str
    -rows [][]str

-- A cell as a number: a decimal as `float.parse` reads it, so not `1_000` or `0x10`. `inf` and `nan` are out by the
-- bound on the size, which keeps the squares of the differences that `Moments` sums within a `float`.
fn number(cell str) -> ?float:
    f := float.parse(cell.trim()) !else return none
    return if (math.abs(f) <= 1e150) f else none

-- The columns whose cells are all numbers or empty, with at least one number.
fn (&Table) number_cols() -> []int:
    res := []int{}
    for 0..self.cols.len() |c|:
        numbers := self.rows.count(|row| number(row[c]) != none)
        blanks := self.rows.count(|row| row[c].trim() == '')
        if numbers > 0 and numbers + blanks == self.rows.len():
            res += c
    return res

-- The numbers of a column. `missing` counts the cells that are empty or not a number.
type Sample:
    values []float = {}
    missing int = 0

fn sample(rows [][]str, col int) -> Sample:
    var s Sample = {}
    for rows |row|:
        if number(row[col]) |x|:
            s.values += x
        else:
            s.missing += 1
    return s

-- The rows that have the same value in a column.
type Group:
    key str
    rows [][]str

-- The groups of the column `by`, in the order of their values.
fn (&Table) groups(by int) -> []Group:
    places := Map[str, int]{}
    res := []Group{}
    for self.rows |row|:
        at := places.get_or_put(row[by], res.len()).*
        if at == res.len():
            res += Group{key: row[by], rows: {}}
        res[at].rows += row
    res.sort(|x, y| x.key < y.key)
    return res

type Summary:
    count int
    missing int
    -- None when there is no number.
    stats ?Stats

type Stats:
    mean float
    -- None for one number, which says nothing about how far they spread.
    sd ?float
    min float
    q1 float
    median float
    q3 float
    max float

fn (&Sample) describe() -> Summary:
    n := self.values.len()
    if n == 0:
        return {count: 0, missing: self.missing, stats: none}
    var m Moments = {}
    for self.values |x|:
        m.add(x)
    -- Only the quartiles need the values in order.
    xs := self.values.clone()
    xs.sort()
    return {count: n, missing: self.missing, stats: Stats{
        mean: m.mean,
        sd: m.sd(),
        min: xs[0],
        q1: quantile(xs, 0.25),
        median: quantile(xs, 0.5),
        q3: quantile(xs, 0.75),
        max: xs.last(),
    }}

-- A running mean and sum of squared differences from it, by Welford's method. One pass is enough, and the sum does
-- not lose its digits as `Σx² - n·mean²` does when the values are large and close together.
type Moments:
    n int = 0
    mean float = 0.0
    m2 float = 0.0

-- Only numbers change, so a shared borrow `&Moments` is enough.
fn (&Moments) add(x float):
    self.n += 1
    d := x - self.mean
    self.mean += d / float(self.n)
    self.m2 += d * (x - self.mean)

-- The standard deviation of a sample, with `n - 1` below.
fn (&Moments) sd() -> ?float:
    return if (self.n < 2) none else math.sqrt(self.m2 / float(self.n - 1))

-- The value at the share `p` of the sorted `xs`, between the two values around it: `p · (n - 1)` is the place in
-- the list, and its fraction says how far to go from one value to the next.
fn quantile(xs []float, p float) -> float:
    at := p * float(xs.len() - 1)
    i := int(at)
    if i + 1 >= xs.len():
        return xs[i]
    return xs[i] + (at - float(i)) * (xs[i + 1] - xs[i])

-- How many values are in each bin of the width `step`, from `lo` up. The last bin takes its upper end too.
type Histogram:
    lo float
    step float
    counts []int

-- More bins than lines on a screen show little, and a huge count would only fill the memory.
const MaxBins = 1000

-- The histogram of one value or more in 1 bin or more. Values that are all the same make one bin.
fn Histogram::of(xs []float, bins int) -> Histogram:
    lo, hi := xs[0], xs[0]
    for xs |x|:
        lo, hi = min(lo, x), max(hi, x)
    n_bins := if (lo == hi) 1 else bins
    step := (hi - lo) / float(n_bins)
    counts := []int(n_bins, 0)
    for xs |x|:
        i := if (step == 0.0) 0 else min(int((x - lo) / step), n_bins - 1)
        counts[i] += 1
    return {lo: lo, step: step, counts: counts}

-- The lower end of the bin `i`, which is the upper end of the one before.
fn (&Histogram) edge(i int) -> float:
    return self.lo + self.step * float(i)

-- Sturges' rule: about `log2(n) + 1` bins.
fn sturges(n int) -> int:
    return max(1, int(math.ceil(math.log2(float(n)))) + 1)

-- Reading

type TableRead enum:
    case table Table
    case mistake Mistake

type Mistake enum:
    case bad_line BadLine
    case empty
    case uneven Uneven

type BadLine(line int, why str)
-- `row` counts from 1 for the header.
type Uneven(row int, cells int, header int)

fn Table::parse(text str, tsv bool) -> TableRead:
    var diag csv.Diag = {}
    rows := csv.parse(text, {sep: if (tsv) '\t' else ','}, &&diag) !else return .mistake(.bad_line({diag.line, diag.msg}))
    if rows.len() == 0:
        return .mistake(.empty)
    if rows.index_by(|row| row.len() != rows[0].len()) |i|:
        return .mistake(.uneven({i + 1, rows[i].len(), rows[0].len()}))
    return .table({cols: rows[0], rows: rows[1..]})

-- Words

-- The mistake in the file `name`.
fn (&Mistake) text(name str) -> str:
    return switch self.*:
        case .bad_line |m| => '%{name}:%{m.line}: %{m.why}'
        case .empty => '%{name} is empty.'
        case .uneven |m| => '%{name}: row %{m.row} has %{m.cells} cells, the header %{m.header}.'

-- A statistic with up to 10 significant digits and without `.0` at the end of a whole number. A number far from 1 gets
-- an exponent, as `1.5e20` and `2.5e-7`: from 10^10 up, 10 digits no longer reach the point, and the zeros that would
-- fill the rest would look like digits.
fn fmt(x float) -> str:
    -- `+ 0.0` turns `-0.0` into `0.0`.
    text := (x + 0.0).fmt({digits: 10}).replace('.0e', 'e')
    return text.strip_suffix('.0') ?else text

const StatNames = [9]str{'count', 'missing', 'mean', 'sd', 'min', '25%', '50%', '75%', 'max'}

-- The cells under `StatNames`, with `-` for what is not known.
fn (&Summary) cells() -> []str:
    res := []str{str(self.count), str(self.missing)}
    s := self.stats ?else return res + []str(StatNames.len() - 2, '-')
    sd := '-'
    if s.sd |x|:
        sd = fmt(x)
    return res + {fmt(s.mean), sd, fmt(s.min), fmt(s.q1), fmt(s.median), fmt(s.q3), fmt(s.max)}

-- One line for each column, after the value of the group when there are groups.
fn stats_table(t &Table, cols []int, by ?int) -> str:
    head := []str{}
    groups := []Group{{key: '', rows: t.rows}}
    if by |b|:
        head += t.cols[b]
        groups = t.groups(b)
    head += 'column'
    lines := [][]str{head + StatNames[..]}
    numeric := []bool(head.len(), false) + []bool(StatNames.len(), true)
    for groups |g|:
        for cols |c|:
            line := []str{}
            if by != none:
                line += g.key
            line += t.cols[c]
            lines += line + sample(g.rows, c).describe().cells()
    return layout(lines, numeric)

-- Rows of cells as columns that line up: text to the left, numbers to the right. A quoted cell of the table can hold
-- a line break or a tab, which would break the lines, so they are written as `\n`, `\r` and `\t`.
fn layout(rows [][]str, numeric []bool) -> str:
    shown := [][]str{}
    for rows |row|:
        cells := []str{}
        for row |cell|:
            cells += cell.replace('\n', '\\n').replace('\r', '\\r').replace('\t', '\\t')
        shown += cells
    widths := []int(rows[0].len(), 0)
    for shown |row|:
        for row |i, cell|:
            widths[i] = max(widths[i], term.display_width(cell))
    lines := []str{}
    for shown |row|:
        cells := []str{}
        for row |i, cell|:
            -- Hangul and CJK take two columns each, so the padding goes by the columns, not the code points.
            pad := ' '.repeat(widths[i] - term.display_width(cell))
            cells += if (numeric[i]) pad + cell else cell + pad
        lines += cells.join('  ').trim_right()
    return lines.join('\n')

-- The bars of a histogram, a line for each bin from the least value to the greatest. A bar is made of whole blocks and
-- an eighth block at its end, so that close counts look different.
fn (&Histogram) bars(width int) -> str:
    n_bins := self.counts.len()
    most := 0
    for self.counts |n|:
        most = max(most, n)
    labels := []str{}
    label_width := 0
    for 0..n_bins |i|:
        to := if (i == n_bins - 1) ']' else ')'
        labels += '[%{fmt(self.edge(i))}, %{fmt(self.edge(i + 1))}%{to}'
        label_width = max(label_width, labels.last().count())
    bar_width := max(width - label_width - 10, 10)
    eighths := [9]str{'', '▏', '▎', '▍', '▌', '▋', '▊', '▉', '█'}
    lines := []str{}
    for self.counts |i, n|:
        units := n * bar_width * 8 / max(most, 1)
        bar := '█'.repeat(units / 8) + eighths[units % 8]
        lines += '%{labels[i].pad_right(label_width)}  %{str(n).pad_left(str(most).len())} %{bar}'.trim_right()
    return lines.join('\n')

-- Program

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(2)

fn col_at(t &Table, name str) -> int:
    return t.cols.index(name) ?else fail('There is no column `%{name}`. Columns: %{t.cols.join(', ')}')

fn read_input(files []str, tsv bool) -> Table:
    name := files.get(0) ?else '-'
    text := (if (name == '-') os.read_stdin() else os.read_file(name)) !else |err|:
        fail('%{name}: %{err}')
    return switch Table.parse(text, tsv or name.ends_with('.tsv')):
        case .table |t| => t
        case .mistake |m| => fail(m.text(name))

-- Trips of a pretend taxi company. The distances are lognormal, as distances of trips tend to be, and a few cells are
-- missing.
fn demo_table() -> Table:
    var rng random.Rng = random.Rng(2026)
    cities := [3]str{'Busan', 'Daegu', 'Seoul'}
    rows := [][]str{}
    for 0..400:
        city := cities[rng.int(0..3)]
        km := math.exp(rng.normal(1.4, 0.6))
        minutes := km * 2.5 + rng.uniform(2, 12)
        fare := 4800 + int(km * 1000.0) / 100 * 100
        tip := if (rng.chance(0.1)) '' else (fare * rng.int(0..16) / 100).fmt()
        rows += {city, km.fmt({places: 1}), minutes.fmt({places: 0}), str(fare), tip}
    return {cols: {'city', 'km', 'minutes', 'fare', 'tip'}, rows: rows}

-- The whole table, the fares of each city and a histogram of the distances.
fn demo():
    table := demo_table()
    print(stats_table(&table, table.number_cols(), none))
    print('')
    print(stats_table(&table, {col_at(&table, 'fare')}, col_at(&table, 'city')))
    print('')
    print(Histogram.of(sample(table.rows, col_at(&table, 'km')).values, 12).bars(72))

fn main():
    args := os.parse_args({'cols', 'by', 'hist', 'bins', 'tsv'})
    files := args.rest[1..]
    if files.len() > 1:
        fail('Give at most one file. Without a file the table is read from stdin.')
    if args.contains('hist') and (args.contains('cols') or args.contains('by')):
        fail('`-hist=` draws one column, without `-cols=` and `-by=`.')
    if args.contains('bins') and !args.contains('hist'):
        fail('`-bins=` goes with `-hist=`.')
    if files.len() == 0 and args.opts.len() == 0 and os.stdin().is_terminal():
        demo()
        return
    table := read_input(files, args.contains('tsv'))

    if args.get('hist') |name|:
        xs := sample(table.rows, col_at(&table, name)).values
        if xs.len() == 0:
            fail('The column `%{name}` has no numbers.')
        bins := sturges(xs.len())
        if args.get('bins') |v|:
            bins = int.parse(v) !else fail('`-bins=%{v}` is not a number.')
            if bins < 1 or bins > MaxBins:
                fail('`-bins=` takes 1 to %{MaxBins}.')
        print(Histogram.of(xs, bins).bars(term.width()))
        return

    cols := []int{}
    if args.get('cols') |names|:
        for names.split(',') |name|:
            cols += col_at(&table, name.trim())
    else:
        cols = table.number_cols()
        if cols.len() == 0:
            fail('No column has only numbers. Pick columns with `-cols=`.')
    var by ?int = none
    if args.get('by') |name|:
        by = col_at(&table, name)
    print(stats_table(&table, cols, by))
