use math
use numeric
use test

rows := {{'city', 'km', 'fare'}, {'Seoul', ' 1.5', '5200'}, {'Busan', '', '7900'}}
m := numeric.from_rows(rows[1..], {cols: {2, 1}, blank: math.nan})!
test.eq('[5200.0  1.5]\n[7900.0  nan]', m.text())
test.eq('[1.0  2.0]\n[3.0  4.0]', numeric.from_rows({{'1', '2'}, {'3', '4'}})!.text())
test.eq(0, numeric.from_rows({})!.len())
-- A column twice, and rows of different lengths when `cols` picks what they all have.
test.eq('[1.0  1.0]\n[2.0  2.0]', numeric.from_rows({{'1', 'x'}, {'2'}}, {cols: {0, 0}})!.text())

fn why(rows [][]str, opts numeric.RowOptions) -> str:
    var d numeric.Diag = {}
    try:
        _ = numeric.from_rows(rows, opts, &&d)!
        return 'ok'
    else |err|:
        return '%{err} %{d.row} %{d.col} %{d.msg}'

test.eq('error.Type 0 0 `city` is not a number.', why(rows, {}))
test.eq('error.Type 1 1 The cell is empty.', why(rows[1..], {cols: {1}}))
test.eq('error.FieldCount 1 1 The row has 1 cells, the first row 2.', why({{'1', '2'}, {'3'}}, {}))
test.eq('error.FieldCount 1 1 The row has 1 cells and none at the index 1.', why({{'1', '2'}, {'3'}}, {cols: {1}}))

-- A vector for each row or column.
a := numeric.matrix({{1, 2, 3}, {4, 6, 8}})
v := numeric.vector({1, 2, 4})
test.eq('[2.0  4.0   7.0]\n[5.0  8.0  12.0]', a.add_row(v).text())
test.eq('[0.0  0.0  -1.0]\n[3.0  4.0   4.0]', a.sub_row(v).text())
test.eq('[1.0   4.0  12.0]\n[4.0  12.0  32.0]', a.mul_row(v).text())
test.eq('[1.0  1.0  0.75]\n[4.0  3.0   2.0]', a.div_row(v).text())
c := numeric.vector({1, 2})
test.eq('[2.0  3.0   4.0]\n[6.0  8.0  10.0]', a.add_col(c).text())
test.eq('[0.0  1.0  2.0]\n[2.0  4.0  6.0]', a.sub_col(c).text())
test.eq('[1.0   2.0   3.0]\n[8.0  12.0  16.0]', a.mul_col(c).text())
test.eq('[1.0  2.0  3.0]\n[2.0  3.0  4.0]', a.div_col(c).text())
-- Views as the matrix and as the vector.
test.assert(a.t().sub_col(v).equal(a.sub_row(v).t()))
test.assert(a.sub_row(a.row(0)).row(0).equal(numeric.zeros(3)))
test.assert(a.sub_col(a[.., 1]).col(1).equal(numeric.zeros(2)))
-- Every column with the mean 0 and the standard deviation 1.
z := a.sub_row(a.mean({axis: 0})).div_row(a.std({axis: 0}))
test.assert(z.mean({axis: 0}).close_to(numeric.zeros(3), 1e-12))
test.assert(z.std({axis: 0}).close_to(numeric.ones(3), 1e-12))

test.eq('[1.0  2.0]\n[4.0  6.0]\n[1.0  2.0]', numeric.stack_rows({a[0, 0..2], a[1, 0..2], c}).text())
test.eq('[1.0  1.0]\n[4.0  2.0]', numeric.stack_cols({a[.., 0], c}).text())
test.eq(0, numeric.stack_rows({}).len())

h := numeric.vector({1, 2, 2, 3, math.nan, 5}).histogram(4)
test.eq('{1, 2, 1, 1}', '%{h.counts}')
test.eq('[1.0  2.0  3.0  4.0  5.0]', h.edges.text())
test.eq('{0, 3}', '%{numeric.full(3, 7).histogram(2).counts}')
test.eq('[6.5  7.0  7.5]', numeric.full(3, 7).histogram(2).edges.text())
-- A column with steps between its numbers: 2 and 6.
test.eq('{1, 0, 1}', '%{a[.., 1].histogram(3).counts}')
-- A range so narrow that the width of a bin has no inverse, or that some edges are equal.
test.eq('{1, 1, 1, 1, 1}', '%{numeric.vector({1e-310, 2e-310, 3e-310, 4e-310, 5e-310}).histogram(5).counts}')
test.eq('{0, 0, 1, 0, 0, 0, 0, 1, 0, 1}', '%{numeric.vector({1e16, 1e16 + 2.0, 1e16 + 4.0}).histogram(10).counts}')
test.eq('{0, 0, 2}', '%{numeric.full(2, 1e300).histogram(3).counts}')
-- Each number is in the bin that the edges tell.
xs := numeric.range(0..1001) * 0.1
g := xs.histogram(77)
for 0..77 |i|:
    above := if (i == 76) xs <= g.edges[77] else xs < g.edges[i + 1]
    test.eq((xs >= g.edges[i]).both(above).count(), g.counts[i])

--cytest: pass
