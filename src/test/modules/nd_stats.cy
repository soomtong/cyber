use nd
use math
use t 'test'

nan := math.nan
v := nd.vector({3, 1, 4, 1, 5})
m := nd.matrix({{1, 2, 3}, {4, 5, 9}})
-- A column with a missing number.
gaps := nd.matrix({{1, 10}, {nan, 20}, {3, 60}})

-- Comparisons give a mask.
t.eq('[true  false  true  false  true]', (v > 1).text())
t.eq('[false  true  false  true  false]', (v <= 1.0).text())
t.eq('[false  true  false  true  false]', (v < 3).text())
t.eq('[true  false  true  false  true]', (v >= 3).text())
t.eq('[false  true  false  true  false]', (v == 1).text())
t.eq('[true  false  true  false  true]', (v != 1).text())
t.eq('[true  true  true  true  true]', (v == v).text())
t.eq('[false  false  true]\n[ true   true  true]', (m > 2).text())
t.eq('[false  true]\n[false  true]\n[ true  true]', (m.t() >= m.t().copy()).both(m.t() > 2).text())
t.eq(true, m.t().equal(m.t().copy()))
t.eq(false, m.t().equal(m.t() + 1))
t.eq(false, m.equal(m[.., 0..2]))
t.eq(false, gaps.equal(gaps))
t.eq(true, nd.zeros(0).equal(nd.zeros(0)))
t.eq(false, nd.zeros(0, 3).equal(nd.zeros(3, 0)))
t.eq(true, (v / 3 * 3).close_to(v, 1e-12))
t.eq(false, v.close_to(v + 0.5, 0.1))
t.eq(true, nd.vector({math.inf}).close_to(nd.vector({math.inf}), 0.1))

-- Masks.
big := v > 2
t.eq(3, big.count())
t.eq(true, big.any())
t.eq(false, big.all())
t.eq(false, (v > 9).any())
t.eq(true, (nd.zeros(0) > 9).all())
t.eq('[false  true  false  true  false]', big.negate().text())
t.eq('[true  false  true  false  false]', big.both(v < 5).text())
t.eq('[true  false  true  false  true]', big.either(v == 5).text())
t.eq('[true  true  true  true  true]', (big == big).text())
t.eq(true, (big != big.negate()).all())
t.eq(true, big.equal(big.copy()))
t.eq(true, big[0])
own := big.copy()
own[0] = false
t.eq(true, big[0])
t.eq(2, own.count())
t.eq([]bool{true, false}, big[..2].to_slice())
t.eq(2, (m > 2)[.., 2].count())

-- Picking with a mask.
t.eq('[3.0  4.0  5.0]', v[big].text())
t.eq('[3.0  4.0  5.0  9.0]', m[m > 2].text())
t.eq('[3.0  4.0  5.0  9.0]', m.t()[m.t() > 2].sorted().text())
t.eq(0, v[v > 9].len())
t.eq('[4.0  5.0  9.0]', m.filter_rows(m[.., 0] > 1).text())
t.eq('[1.0  4.0]\n[3.0  9.0]', m.t().filter_rows(m[0, ..] != 2).text())
t.eq('[] of the shape [0, 3]', m.filter_rows(m[.., 0] > 9).text())
w := v.copy()
w[w == 1] = 0
w[w > 4] = 4.5
t.eq('[3.0  0.0  4.0  0.0  4.5]', w.text())
q := m.copy()
q[q > 4] = -1
t.eq('[1.0   2.0   3.0]\n[4.0  -1.0  -1.0]', q.text())
t.eq('[3.0  0.0  4.0  0.0  5.0]', nd.where(big, v, 0).text())
t.eq('[1.0  1.0  1.0  1.0  1.0]', nd.where(big, 1, v).text())
t.eq('[1.0  0.0  1.0  0.0  1.0]', nd.where(big, 1, 0).text())
t.eq('[3.0  2.0  4.0  2.0  5.0]', nd.where(big, v, v * 2).text())
t.eq('[0.0  0.0  3.0]\n[4.0  5.0  9.0]', nd.where(m > 2, m, 0).text())

-- Statistics of all numbers.
t.eq(1.0, v.min())
t.eq(5.0, v.max())
t.eq(1, v.argmin())
t.eq(4, v.argmax())
t.eq(1.0, m.min())
t.eq(9.0, m.max())
t.eq('[3.0  4.0  8.0  9.0  14.0]', v.cumsum().text())
t.eq(3.2, v.variance())
t.eq(2.56, v.variance({ddof: 0}))
t.eq(1.6, v.std({ddof: 0}))
t.eq(true, math.abs(v.std() - 1.788854381999832) < 1e-15)
t.eq(8.0, m.variance())
t.eq(3.0, v.median())
t.eq(3.5, m.median())
t.eq(1.0, v.quantile(0.25))
t.eq(1.0, v.quantile(0))
t.eq(5.0, v.quantile(1))
t.eq(4.6, v.quantile(0.9))
t.eq('[1.0  1.0  3.0  4.0  5.0]', v.sorted().text())
t.eq('[3.0  1.0  4.0  1.0  5.0]', v.text())
t.eq([]int{1, 3, 0, 2, 4}, v.argsort())
t.eq(true, math.is_nan(nd.vector({1}).std()))
t.eq(true, math.is_nan(nd.zeros(0).std()))
t.eq(true, math.is_nan(nd.zeros(0).median()))
t.eq(math.inf, nd.vector({1, math.inf, math.inf}).quantile(0.75))

-- Of each column and row.
t.eq('[1.0  2.0  3.0]', m.min({axis: 0}).text())
t.eq('[3.0  9.0]', m.max({axis: 1}).text())
t.eq('[2.5  3.5  6.0]', m.median({axis: 0}).text())
t.eq('[2.5  7.0]', m.quantile(0.75, {axis: 1}).text())
t.eq('[4.5  4.5  18.0]', m.variance({axis: 0}).text())
t.eq('[1.5  1.5  3.0]', m.std({axis: 0, ddof: 0}).text())
t.eq('[1.0  7.0]', m.variance({axis: 1}).text())

-- NaN spreads unless it is left out.
t.eq('[nan  30.0]', gaps.mean({axis: 0}).text())
t.eq('[2.0  30.0]', gaps.mean({axis: 0, skip_nan: true}).text())
t.eq('[4.0  90.0]', gaps.sum({axis: 0, skip_nan: true}).text())
t.eq('[nan  10.0]', gaps.min({axis: 0}).text())
t.eq('[3.0  60.0]', gaps.max({axis: 0, skip_nan: true}).text())
t.eq('[2.0  20.0]', gaps.median({axis: 0, skip_nan: true}).text())
t.eq('[nan  20.0]', gaps.median({axis: 0}).text())
t.eq('[2.0  700.0]', gaps.variance({axis: 0, skip_nan: true}).text())
none_left := nd.full(2, 2, nan)
t.eq('[nan  nan]', none_left.mean({axis: 0, skip_nan: true}).text())
t.eq('[nan  nan]', none_left.min({axis: 0, skip_nan: true}).text())
t.eq('[0.0  0.0]', none_left.sum({axis: 0, skip_nan: true}).text())
miss := gaps[.., 0]
t.eq(1, miss.is_nan().count())
t.eq('[1.0  3.0]', miss.drop_nan().text())
t.eq('[1.0  0.0  3.0]', miss.fill_nan(0).text())
t.eq(5, gaps.drop_nan().len())
t.eq(true, math.is_nan(miss.max()))
t.eq(true, math.is_nan(miss.median()))
t.eq(1, miss.argmax())
t.eq('[1.0  3.0  nan]', miss.sorted().text())
t.eq([]int{0, 2, 1}, miss.argsort())

-- Functions of each number.
r := nd.vector({-1.5, 0.25, 2.5})
t.eq('[1.5  0.25  2.5]', r.abs().text())
t.eq('[nan  0.5  1.58114]', r.sqrt().text())
t.eq('[-2.0  0.0  3.0]', r.round().text())
t.eq('[-2.0  0.0  2.0]', r.floor().text())
t.eq('[-1.0  1.0  3.0]', r.ceil().text())
t.eq('[0.0  0.25  1.0]', r.clip(0, 1).text())
t.eq(true, r.exp().ln().close_to(r, 1e-15))
t.eq('[-3.0  0.5  5.0]', r.map(|x| x * 2.0).text())
t.eq('[1.0  2.0]\n[2.0  3.0]', nd.matrix({{1, 4}, {4, 9}}).t().sqrt().text())

-- A column has the same sum alone and with the other columns, to the last digit.
wide := (nd.range(0..700 * 11).reshape(700, 11) * 0.7).map(|x| math.sin(x) * 1e6)
by_col := wide.sum({axis: 0})
by_row := wide.t().sum({axis: 1})
for 0..11 |c|:
    t.eq(wide[.., c].sum(), by_col[c])
    t.eq(wide[.., c].sum(), by_row[c])
    t.eq(wide[.., c].variance(), wide.variance({axis: 0})[c])

--cytest: pass