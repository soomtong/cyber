use numeric
use math
use t 'test'

-- Making arrays.
v := numeric.vector({1, 2.5, 4})
t.eq(3, v.len())
t.eq(2.5, v[1])
t.eq('[1.0  2.5  4.0]', v.text())
m := numeric.matrix({{1, 2, 3}, {4, 5, 6}})
t.eq(2, m.rows())
t.eq(3, m.cols())
t.eq(6, m.len())
t.eq(2, m.shape()[0])
t.eq(3, m.shape()[1])
t.eq('[1.0  2.0  3.0]\n[4.0  5.0  6.0]', m.text())
var lit numeric.Matrix = {{1, 2}, {3, 4}}
t.eq(3.0, lit[1, 0])
t.eq(2.0, numeric.Vector{1, 2}[1])
t.eq('[0.0  0.0]', numeric.zeros(2).text())
t.eq('[1.0]\n[1.0]', numeric.ones(2, 1).text())
t.eq('[7.0  7.0]', numeric.full(1, 2, 7).text())
t.eq('[2.0  3.0  4.0]', numeric.range(2..5).text())
t.eq(0, numeric.range(5..2).len())
t.eq('[0.0  0.25  0.5  0.75  1.0]', numeric.linspace(0, 1, 5).text())
t.eq(0.3, numeric.linspace(0.1, 0.3, 7)[6])
t.eq('[2.0]', numeric.linspace(2, 9, 1).text())
t.eq(0, numeric.linspace(2, 9, 0).len())
t.eq('[1.0  0.0]\n[0.0  1.0]', numeric.identity(2).text())

-- The numbers are copied from the slice.
src := []float{1, 2}
own := numeric.vector(src)
src[0] = 9.0
t.eq(1.0, own[0])
out := own.to_slice()
out[0] = 9.0
t.eq(1.0, own[0])

-- Views share the numbers.
t.eq('[2.0  5.0]', m[.., 1].text())
t.eq('[5.0  6.0]', m[1, 1..].text())
t.eq('[2.0  3.0]', m[..1, 1..].reshape(2).text())
t.eq('[1.0  4.0]\n[2.0  5.0]\n[3.0  6.0]', m.t().text())
t.eq('[4.0  5.0  6.0]', m.row(1).text())
t.eq('[3.0  6.0]', m.col(2).text())
t.eq('[2.0  3.0]', numeric.range(0..5)[2..4].text())
t.eq('[3.0  4.0]', numeric.range(0..5)[3..].text())
t.eq('[0.0  1.0]', numeric.range(0..5)[..2].text())
t.eq(5, numeric.range(0..5)[..].len())
a := m.copy()
col := a[.., 1]
col += 10.0
col[0] = 0.5
t.eq('[1.0   0.5  3.0]\n[4.0  15.0  6.0]', a.text())
b := a
b[0, 0] = -1
t.eq(-1.0, a[0, 0])
t.eq(1.0, m[0, 0])
t.eq('[-1.0   4.0]\n[ 0.5  15.0]\n[ 3.0   6.0]', a.reshape(6).reshape(2, 3).t().text())
t.eq('[-1.0  4.0  0.5  15.0  3.0  6.0]', a.t().copy().reshape(6).text())

-- Writing to parts.
w := numeric.zeros(3, 3)
w[0, ..] = 1
w[.., 2] = 2.5
w[1, 1..] = numeric.vector({7, 8})
w[1.., 0] = numeric.vector({3, 4})
w[2.., 1..] = numeric.full(1, 2, 9)
t.eq('[1.0  1.0  2.5]\n[3.0  7.0  8.0]\n[4.0  9.0  9.0]', w.text())
w[0..2, 0..2] = 0
w[.., 0] += 1
t.eq('[1.0  0.0  2.5]\n[1.0  0.0  8.0]\n[5.0  9.0  9.0]', w.text())
x := numeric.zeros(4)
x[1..3] = 5
x[3..] = numeric.vector({2})
x[0] += 1.5
t.eq('[1.5  5.0  5.0  2.0]', x.text())

-- Arithmetic with an array and with a number on both sides.
k := 2
t.eq('[2.0  5.0  8.0]', (v + v).text())
t.eq('[0.0  0.0  0.0]', (v - v).text())
t.eq('[1.0  6.25  16.0]', (v * v).text())
t.eq('[1.0  1.0  1.0]', (v / v).text())
t.eq('[1.0  6.25  16.0]', (v ** 2).text())
t.eq('[2.0  5.0  8.0]', (v * k).text())
t.eq('[2.0  5.0  8.0]', (k * v).text())
t.eq('[1.5  3.0  4.5]', (0.5 + v).text())
t.eq('[1.0  -0.5  -2.0]', (2 - v).text())
t.eq('[4.0  1.6  1.0]', (4 / v).text())
t.eq('[2.0  4.0]', (2 ** numeric.vector({1, 2})).text())
t.eq('[-1.0  -2.5  -4.0]', (-v).text())
t.eq('[inf  nan]', (numeric.vector({1, 0}) / 0).text())
t.eq('[nan  1.0]', numeric.vector({-math.nan, 1}).text())
y := v.copy()
y += v
y -= 1
y *= 2.0
y /= v
t.eq('[2.0  3.2  3.5]', y.text())

-- An operand that overlaps the target is read before it changes.
sq := numeric.range(0..9).reshape(3, 3)
sq += sq.t()
t.eq('[0.0   4.0   8.0]\n[4.0   8.0  12.0]\n[8.0  12.0  16.0]', sq.text())
sh := numeric.range(0..12)
sh[1..] = sh[..11]
t.eq('[0.0  0.0  1.0  2.0  3.0  4.0  5.0  6.0  7.0  8.0  9.0  10.0]', sh.text())
self_add := numeric.range(0..3)
self_add += self_add
t.eq('[0.0  2.0  4.0]', self_add.text())
two := numeric.matrix({{1, 2}, {3, 4}})
two[.., 0] = two[.., 1]
t.eq('[2.0  2.0]\n[4.0  4.0]', two.text())

-- Sums.
t.eq(21.0, m.sum())
t.eq('[5.0  7.0  9.0]', m.sum({axis: 0}).text())
t.eq('[6.0  15.0]', m.sum({axis: 1}).text())
t.eq(3.5, m.mean())
t.eq('[2.5  3.5  4.5]', m.mean({axis: 0}).text())
t.eq('[2.0  5.0]', m.mean({axis: 1}).text())
t.eq(0.0, numeric.zeros(0).sum())
t.eq(true, math.is_nan(numeric.zeros(0).mean()))
t.eq('[0.0  0.0  0.0]', numeric.zeros(0, 3).sum({axis: 0}).text())
t.eq(0, numeric.zeros(0, 3).sum({axis: 1}).len())
t.eq(true, math.is_nan(numeric.vector({1, math.nan}).sum()))
-- Adding a million numbers one after another would be off by 1.3e-6.
t.eq(true, math.abs(numeric.full(1000000, 0.1).sum() - 100000.0) < 1e-9)

-- Empty arrays and empty views.
t.eq('[] of the shape [0]', numeric.zeros(0).text())
t.eq('[] of the shape [0, 3]', numeric.zeros(0, 3).text())
t.eq(0, numeric.zeros(0, 3)[.., 1].len())
t.eq(0, m[2.., 1].len())
t.eq(0, v[3..].len())
t.eq(0, (numeric.zeros(0, 3) + numeric.zeros(0, 3)).len())
t.eq(0, numeric.matrix({}).rows())
v[3..] = 5
t.eq(4.0, v[2])

-- Every width and step gives what a loop gives: the kernels take 8 numbers at a time.
for 0..20 |cols|:
    big := numeric.range(0..3 * 40).reshape(3, 40)
    part := big[.., cols..2 * cols]
    across := big.t()[cols..2 * cols, ..]
    total := 0.0
    for 0..3 |r|:
        row := 0.0
        for 0..cols |c|:
            n := float(r * 40 + cols + c)
            row += n
            t.eq(n * 2.0 + 1.0, (part * 2 + 1)[r, c])
            t.eq(n * 2.0 + 1.0, (across * 2 + 1)[c, r])
            t.eq(n + n, (part + across.t())[r, c])
            t.eq(1.0 - n, (1 - across)[c, r])
        t.eq(row, part.sum({axis: 1})[r])
        t.eq(row, across.sum({axis: 0})[r])
        total += row
    t.eq(total, part.sum())
    t.eq(total, across.sum())
    for 0..cols |c|:
        t.eq(float(3 * (cols + c) + 120), part.sum({axis: 0})[c])
        t.eq(float(3 * (cols + c) + 120), across.sum({axis: 1})[c])

-- A view and its copy have the same sum, to the last digit.
tenths := numeric.range(0..3000).reshape(1000, 3) * 0.1
t.eq(tenths.t().copy().sum(), tenths.t().sum())
t.eq(tenths.copy()[.., 1].copy().sum(), tenths[.., 1].sum())
t.eq(tenths[.., 1].sum(), tenths.sum({axis: 0})[1])

-- A loop over a vector.
acc := []float{}
for m[.., 1] |n|:
    acc += n
t.eq(2, acc.len())
t.eq(5.0, acc[1])

-- A long dimension is cut.
long := numeric.range(0..21).text()
t.eq('[0.0  1.0  2.0  3.0  4.0  ...  16.0  17.0  18.0  19.0  20.0]', long)
tall := numeric.zeros(21, 1).text().split('\n')
t.eq(11, tall.len())
t.eq('...', tall[5])

-- An integer literal expression is an `int` on either side of an array operator (N-312, N-150).
ones3 := numeric.ones(float, 3)
t.eq('[4.0  4.0  4.0]', ((7 / 2) + ones3).text())
t.eq('[4.0  4.0  4.0]', (ones3 + (7 / 2)).text())

--cytest: pass