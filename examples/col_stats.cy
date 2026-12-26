-- Sums up the number columns of a CSV or TSV table, as `datamash` and the `describe` of pandas do:
--   cyber examples/col_stats.cy trips.csv
--   cyber examples/col_stats.cy -cols=distance,fare -by=city trips.csv
--   cyber examples/col_stats.cy -hist=fare -bins=12 trips.csv
--   cat data.tsv | cyber examples/col_stats.cy -tsv
--   cyber examples/col_stats.cy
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

fn fail(msg str) -> never:
    eprint(msg)
    os.exit(2)

type Table:
    cols []str
    rows [][]str

-- The numbers of a column. `missing` counts the cells that are empty or not a number.
type Sample:
    values  []float = {}
    missing int = 0

-- What `describe` gives.
type Stats:
    count   int
    missing int
    mean    float
    sd      float
    min     float
    q1      float
    median  float
    q3      float
    max     float

-- A running mean and sum of squared differences from it, by Welford's method. One pass is enough, and the sum does
-- not lose its digits as `Σx² - n·mean²` does when the values are large and close together.
type Moments:
    n    int = 0
    mean float = 0.0
    m2   float = 0.0

-- Only numbers change, so a shared borrow `&Moments` is enough.
fn (&Moments) add(x float):
    self.n += 1
    d := x - self.mean
    self.mean += d / float(self.n)
    self.m2 += d * (x - self.mean)

-- The standard deviation of a sample, with `n - 1` below. It is NaN for fewer than two values.
fn (&Moments) sd() -> float:
    if self.n < 2:
        return math.nan
    return math.sqrt(self.m2 / float(self.n - 1))

-- The value at the share `p` of the sorted `xs`, between the two values around it: `p · (n - 1)` is the place in
-- the list, and its fraction says how far to go from one value to the next.
fn quantile(xs []float, p float) -> float:
    at := p * float(xs.len() - 1)
    i := int(at)
    if i + 1 >= xs.len():
        return xs[i]
    return xs[i] + (at - float(i)) * (xs[i + 1] - xs[i])

fn describe(s Sample) -> Stats:
    if s.values.len() == 0:
        return {count: 0, missing: s.missing, mean: math.nan, sd: math.nan, min: math.nan, q1: math.nan,
            median: math.nan, q3: math.nan, max: math.nan}
    var m Moments = {}
    for s.values |x|:
        m.add(x)
    -- Only the quartiles need the values in order.
    xs := s.values.clone()
    xs.sort()
    return Stats{
        count: xs.len(),
        missing: s.missing,
        mean: m.mean,
        sd: m.sd(),
        min: xs[0],
        q1: quantile(xs, 0.25),
        median: quantile(xs, 0.5),
        q3: quantile(xs, 0.75),
        max: xs.last(),
    }

-- A cell as a number. `float.parse` reads Cyber's own forms too (`1_000`, `0x10`, `inf`, `nan`), which a table does not
-- mean as numbers. The bound on the size keeps the squares of the differences that `Moments` sums within a `float`.
fn number(cell str) -> ?float:
    text := cell.trim()
    if text.contains('_') or text.contains('x') or text.contains('X'):
        return none
    f := float.parse(text) !else return none
    return if (math.abs(f) <= 1e150) f else none

fn sample(t &Table, col int, rows []int) -> Sample:
    var s Sample = {}
    for rows |r|:
        if number(t.rows[r][col]) |x|:
            s.values += x
        else:
            s.missing += 1
    return s

-- The columns whose cells are all numbers or empty, with at least one number.
fn number_cols(t &Table) -> []int:
    res := []int{}
    for 0..t.cols.len() |c|:
        numbers, others := 0, 0
        for t.rows |row|:
            if number(row[c]) != none:
                numbers += 1
            else row[c].trim() != '':
                others += 1
        if numbers > 0 and others == 0:
            res += c
    return res

fn col_at(t &Table, name str) -> int:
    return t.cols.index(name) ?else fail('There is no column `%{name}`. Columns: %{t.cols.join(', ')}')

-- A statistic with up to 10 significant digits and without `.0` at the end of a whole number. `fmt` writes no exponent,
-- so a number far from 1 gets one here, as `1.5e+20` and `2.5e-7`. From 10^10 up, 10 digits no longer reach the point,
-- and the zeros that would fill the rest would look like digits.
fn fmt(x float) -> str:
    if math.is_nan(x):
        return '-'
    size := math.abs(x)
    if size < 1e10 and (size >= 1e-5 or size == 0):
        return plain(x)
    e := int(math.floor(math.log10(size)))
    mantissa := plain(x / 10.0 ** float(e))
    -- Rounding can carry `9.9999999999` up to `10`.
    if mantissa.trim_left('-').starts_with('10'):
        e += 1
        mantissa = plain(x / 10.0 ** float(e))
    sign := if (e < 0) '' else '+'
    return '%{mantissa}e%{sign}%{e}'

fn plain(x float) -> str:
    -- `+ 0.0` turns `-0.0` into `0.0`.
    text := (x + 0.0).fmt({digits: 10})
    return text.strip_suffix('.0') ?else text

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
            widths[i] = max(widths[i], cell.count())
    lines := []str{}
    for shown |row|:
        cells := []str{}
        for row |i, cell|:
            cells += if (numeric[i]) cell.pad_left(widths[i]) else cell.pad_right(widths[i])
        lines += cells.join('  ').trim_right()
    return lines.join('\n')

const StatNames = [9]str{'count', 'missing', 'mean', 'sd', 'min', '25%', '50%', '75%', 'max'}

fn stat_cells(s Stats) -> []str:
    return {str(s.count), str(s.missing), fmt(s.mean), fmt(s.sd), fmt(s.min), fmt(s.q1), fmt(s.median), fmt(s.q3),
        fmt(s.max)}

-- One line for each column, after the value of the group when there are groups.
fn stats_table(t &Table, cols []int, by ?int) -> str:
    head := []str{}
    if by |b|:
        head += t.cols[b]
    head += 'column'
    rows := [][]str{head + StatNames[..]}
    numeric := []bool(head.len(), false) + []bool(StatNames.len(), true)
    for groups(t, by) |g|:
        for cols |c|:
            row := []str{}
            if by != none:
                row += g.key
            row += t.cols[c]
            rows += row + stat_cells(describe(sample(t, c, g.rows)))
    return layout(rows, numeric)

-- The rows that have the same value in a column.
type Group:
    key  str
    rows []int

-- The groups of the column `by`, in the order of their values. Without `by`, one group of all rows.
fn groups(t &Table, by ?int) -> []Group:
    b := by ?else return {Group{key: '', rows: all_rows(t)}}
    places := Map[str, int]{}
    res := []Group{}
    for t.rows |r, row|:
        at := places.get_or_put(row[b], res.len()).*
        if at == res.len():
            res += Group{key: row[b], rows: {}}
        res[at].rows += r
    res.sort(|x, y| x.key < y.key)
    return res

fn all_rows(t &Table) -> []int:
    res := []int{}
    for 0..t.rows.len() |r|:
        res += r
    return res

-- The bars of a histogram, a line for each bin from the least value to the greatest. The last bin takes its upper end
-- too. A bar is made of whole blocks and an eighth block at its end, so that close counts look different.
fn histogram(xs []float, bins int, width int) -> str:
    lo, hi := xs[0], xs[0]
    for xs |x|:
        lo, hi = min(lo, x), max(hi, x)
    -- Values that are all the same make one bin.
    n_bins := if (lo == hi) 1 else bins
    counts := []int(n_bins, 0)
    step := (hi - lo) / float(n_bins)
    for xs |x|:
        i := if (step == 0.0) 0 else min(int((x - lo) / step), n_bins - 1)
        counts[i] += 1
    most := 0
    for counts |n|:
        most = max(most, n)
    labels := []str{}
    for 0..n_bins |i|:
        to := if (i == n_bins - 1) ']' else ')'
        labels += '[%{fmt(lo + step * float(i))}, %{fmt(lo + step * float(i + 1))}%{to}'
    label_width := 0
    for labels |l|:
        label_width = max(label_width, l.count())
    bar_width := max(width - label_width - 10, 10)
    eighths := [9]str{'', '▏', '▎', '▍', '▌', '▋', '▊', '▉', '█'}
    lines := []str{}
    for counts |i, n|:
        units := n * bar_width * 8 / max(most, 1)
        bar := '█'.repeat(units / 8) + eighths[units % 8]
        lines += '%{labels[i].pad_right(label_width)}  %{str(n).pad_left(str(most).len())} %{bar}'.trim_right()
    return lines.join('\n')

-- More bins than lines on a screen show little, and a huge count would only fill the memory.
const MaxBins = 1000

-- Sturges' rule: about `log2(n) + 1` bins.
fn sturges(n int) -> int:
    return max(1, int(math.ceil(math.log2(float(n)))) + 1)

fn read_table(name str, text str, tsv bool) -> Table:
    var diag csv.Diag = {}
    opts := csv.Options{sep: if (tsv) '\t' else ','}
    rows := csv.parse(text, opts, &&diag) !else fail('%{name}:%{diag.line}: %{diag.msg}')
    if rows.len() == 0:
        fail('%{name} is empty.')
    for rows[1..] |i, row|:
        if row.len() != rows[0].len():
            fail('%{name}: row %{i + 2} has %{row.len()} cells, the header %{rows[0].len()}.')
    return {cols: rows[0], rows: rows[1..]}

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
    print(stats_table(&table, number_cols(&table), none))
    print('')
    print(stats_table(&table, {col_at(&table, 'fare')}, col_at(&table, 'city')))
    print('')
    print(histogram(sample(&table, col_at(&table, 'km'), all_rows(&table)).values, 12, 72))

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
        xs := sample(&table, col_at(&table, name), all_rows(&table)).values
        if xs.len() == 0:
            fail('The column `%{name}` has no numbers.')
        bins := sturges(xs.len())
        if args.get('bins') |v|:
            bins = int.parse(v) !else fail('`-bins=%{v}` is not a number.')
            if bins < 1 or bins > MaxBins:
                fail('`-bins=` takes 1 to %{MaxBins}.')
        print(histogram(xs, bins, term.width()))
        return

    cols := []int{}
    if args.get('cols') |names|:
        for names.split(',') |name|:
            cols += col_at(&table, name.trim())
    else:
        cols = number_cols(&table)
        if cols.len() == 0:
            fail('No column has only numbers. Pick columns with `-cols=`.')
    var by ?int = none
    if args.get('by') |name|:
        by = col_at(&table, name)
    print(stats_table(&table, cols, by))

fn read_input(files []str, tsv bool) -> Table:
    name := files.get(0) ?else '-'
    text := (if (name == '-') os.read_stdin() else os.read_file(name)) !else |err|:
        fail('%{name}: %{err}')
    return read_table(name, text, tsv or name.ends_with('.tsv'))
