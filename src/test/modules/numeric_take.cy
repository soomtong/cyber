use numeric
use t 'test'

prices := numeric.vector({5200, 7900, 3100, 8800, 4500})
t.eq('[8800.0  5200.0  8800.0]', prices.take({3, 0, 3}).text())
t.eq(0, prices.take({}).len())

-- The result has its own numbers.
own := prices.take({0, 1})
own += 1
t.eq(5200.0, prices[0])

-- Through views with steps.
m := numeric.matrix({{1, 2, 3}, {4, 5, 6}, {7, 8, 9}})
t.eq('[8.0  2.0]', m[.., 1].take({2, 0}).text())
t.eq('[7.0  8.0  9.0]\n[1.0  2.0  3.0]', m.take_rows({2, 0}).text())
t.eq('[3.0  1.0]\n[6.0  4.0]\n[9.0  7.0]', m.take_cols({2, 0}).text())
t.eq('[2.0  5.0  8.0]', m.t().take_rows({1}).text())
t.eq('[6.0  5.0]\n[9.0  8.0]', m[1.., 1..].take_cols({1, 0}).text())
t.eq('[] of the shape [0, 3]', m.take_rows({}).text())
t.eq('[] of the shape [3, 0]', m.take_cols({}).text())
t.eq('[] of the shape [2, 0]', numeric.zeros(3, 0).take_rows({2, 1}).text())

-- The rows in the order of a column, and the first ones.
table := numeric.matrix({{5200, 3}, {7900, 1}, {3100, 9}})
order := table[.., 0].argsort()
t.eq('[3100.0  9.0]\n[5200.0  3.0]\n[7900.0  1.0]', table.take_rows(order).text())
t.eq('[7900.0  1.0]\n[5200.0  3.0]', table.take_rows((-table[.., 0]).argsort()[..2]).text())

-- The other types.
t.eq('[9  5]', numeric.vector(int, {5, 3, 9}).take({2, 0}).text())
t.eq('[2.5  2.5]', numeric.vector(f32, {0.1, 2.5}).take({1, 1}).text())
t.eq('[3  4]\n[1  2]', numeric.matrix(int, {{1, 2}, {3, 4}}).take_rows({1, 0}).text())

--cytest: pass
