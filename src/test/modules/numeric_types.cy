use math
use numeric
use t 'test'

-- Arrays of `int` follow the rules of `int`: whole results, `/` without a fraction.
v := numeric.vector(int, {5, 3, 9})
t.eq('[10  6  18]', (v * 2).text())
t.eq('[9  5  17]', (2 * v - 1).text())
t.eq('[2  1  4]', (v / 2).text())
t.eq('[-2  -1  -4]', (v / -2).text())
t.eq('[25  9  81]', (v ** 2).text())
t.eq('[0  0  0]', (v ** -1).text())
t.eq('[1  -1  1  0]', (numeric.vector(int, {1, -1, -1, 0}) ** numeric.vector(int, {-5, -1, -2, -1})).text())
t.eq('[-5  -3  -9]', (-v).text())
t.eq('[100  33  11]', (100 / numeric.vector(int, {1, 3, 9})).text())
t.eq('[5  3  9]', (-v).abs().text())
t.eq('[5  4  6]', v.clip(4, 6).text())
t.eq('[10  6  18]', (v + v).text())

-- Beyond the whole numbers that a `float` can tell apart.
big := numeric.vector(int, {9007199254740993, 1})
t.eq(9007199254740994, big.sum())
t.eq(9007199254740993, big.max())
t.eq(0, big.argmax())
t.eq({1, 0}, big.argsort())
t.eq({1, 9007199254740993}, big.sorted().to_slice())
t.eq({9007199254740993, 9007199254740994}, big.cumsum().to_slice())
t.eq('[9223372036854775807  -9223372036854775808]', numeric.vector(int, {int.max, int.min}).text())

-- Only the total has to fit, not the sums on the way.
t.eq(int.max, numeric.vector(int, {int.max, 1, -1}).sum())
t.eq(0, numeric.zeros(int, 0).sum())

-- In place, through views, and with masks.
w := v.copy()
w += 1
w *= v
w[0..1] = 0
w[w > 50] = 7
t.eq('[0  12  7]', w.text())
t.eq('[5  3  9]', v.text())
t.eq('[5  9]', v[v > 4].text())
t.eq('[5  0  9]', numeric.where(v > 4, v, 0).text())
t.eq('[0  3  0]', numeric.where(v > 4, 0, v).text())
t.eq(true, v.equal(v.copy()))
t.eq('[25  9  81]', v.map(|x| x * x).text())
t.eq(true, numeric.zeros(int, int.max, 0).abs().equal(numeric.zeros(int, int.max, 0)))

m := numeric.matrix(int, {{1, 2, 3}, {4, 5, 6}})
t.eq('[5  7  9]', m.sum({axis: 0}).text())
t.eq('[6  15]', m.sum({axis: 1}).text())
t.eq('[3  6]', m.max({axis: 1}).text())
t.eq('[1  2  3]', m.min({axis: 0}).text())
t.eq('[2.5  3.5  4.5]', m.mean({axis: 0}).text())
t.eq(3.5, m.mean())
t.eq(16, m.t()[1.., ..].sum())
t.eq(3.5, m.median())
t.eq('[2.5  3.5  4.5]', m.median({axis: 0}).text())
t.eq(2.0, numeric.vector(int, {1, 3, 5}).std())
t.eq('[0  0  0]\n[3  3  3]', m.sub_row(m.row(0)).text())
sq := numeric.matrix(int, {{1, 2}, {3, 4}})
sq += sq.t()
t.eq('[2  5]\n[5  8]', sq.text())
sq[0, ..] = numeric.vector(int, {0, 1})
sq[.., 0] = 6
t.eq('[6  1]\n[6  8]', sq.text())
t.eq('[6  8]', sq.filter_rows(sq[.., 1] > 1).text())

-- `f32` rounds to about 7 digits. A number next to the array takes its type.
f := numeric.vector(f32, {0.1, 2.5})
x := 2.5
t.eq('[0.25  6.25]', (f * x).text())
t.eq('[1.25  7.25]', (2.5 * f + 1).text())
t.eq(f32(0.1), f[0])
t.eq(f32(2.5), f.max())
t.eq(float(f32(0.1)) + 2.5, f.sum())
t.eq('[0.1  2.6]', f.cumsum().text())
t.eq({1, 0}, (-f).argsort())
t.eq('[0.0  1.0]', numeric.vector(f32, {-0.0, -1}).abs().text())
gaps := numeric.vector(f32, {1, f32(math.nan)})
t.eq('[1.0  0.0]', gaps.fill_nan(0).text())
t.eq('[1.0]', gaps.drop_nan().text())
t.eq('[1.5  2.5]', numeric.where(f < 1, 1.5, f).text())
t.eq('[2.5  2.5]', numeric.where(f < 1, x, f).text())
t.eq('[0.1  2.5]', numeric.where(f < 1, f, x).text())
t.eq('[0.1  2.5]', f.clip(0, x).text())
t.eq('[1.0  2.5]', gaps.fill_nan(x).text())

-- From one type to another.
t.eq('[2  -2  0]', numeric.vector({2.9, -2.9, 0.5}).to(int).text())
t.eq('[5.0  3.0  9.0]', v.to(float).text())
t.eq('[2.5  1.5  4.5]', (v.to(f32) / 2).text())
t.eq('[1  0  1]', (v > 3).to(int).text())
t.eq(2.0 / 3.0, (v > 3).to(float).mean())
t.eq('[1.0  4.0]\n[2.0  5.0]\n[3.0  6.0]', m.t().to(float).text())
same := v.to(int)
same += 1
t.eq('[5  3  9]', v.text())

-- The names of the types, and literals.
var counts numeric.IntVector = {4, 5}
var table numeric.IntMatrix = {{1, 2}, {3, 4}}
var small numeric.F32Vector = {1, 2}
var wide numeric.F32Matrix = {{1, 2}, {3, 4}}
t.eq(9 + 10, counts.sum() + table.sum())
t.eq(3.0 + 10.0, small.sum() + wide.sum())
t.eq('[0  0]\n[0  0]', numeric.zeros(int, 2, 2).text())
t.eq('[1  1]', numeric.ones(int, 2).text())
t.eq('[7  7]\n[7  7]', numeric.full(int, 2, 2, 7).text())

-- Rows longer than a vector register, so that the fast loop and the rest both run.
for {1, 7, 8, 9, 31} |n|:
    a := numeric.range(0..n).to(int)
    fs := a.to(f32)
    t.eq(n * (n - 1) / 2, a.sum())
    t.eq(true, (a * 3 - a).equal(a + a))
    t.eq(true, (fs * 3 - fs).equal(fs + fs))
    t.eq(true, (a + a).to(float).equal(numeric.range(0..n) * 2))
    t.eq(n - 1, (a > 0).count())
    t.eq(n - 1, (fs > 0).count())

--cytest: pass
