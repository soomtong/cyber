-- An array without elements can have a dimension as long as an `int`, with no memory to bound it (N-285). A kernel
-- that went over its rows did not end, and an interrupt did not stop it. Not on wasm32, where the length does not fit.
use numeric
use test

for {numeric.zeros(int.max, 0), numeric.zeros(0, int.max).t()} |a|:
    test.eq(int.max, a.rows())
    test.eq(0, (a + 1).len())
    test.eq(0, (a + a).len())
    test.eq(0, (-a).copy().len())
    test.eq(0, a.sqrt().clip(0, 1).fill_nan(0).to_slice().len())
    test.eq(0.0, a.sum())
    test.eq(true, a.equal(a))
    test.eq(true, a.close_to(a, 0.1))
    mask := (a > 1).both(a == a).negate()
    test.eq(0, mask.count())
    test.eq(false, mask.any())
    test.eq(0, a[mask].len())
    test.eq(0, numeric.where(mask, a, a).len())
    test.eq(0, a.is_nan().len())
    test.eq(0, a.drop_nan().len())
    test.eq(0, a.add_row(numeric.zeros(0)).len())
    test.eq(0, a.sum({axis: 0}).len())
    test.eq(0.0, a.std({axis: 0}).dot(numeric.zeros(0)))
    b := a
    b.fill(1)
    b.assign(a)
    b += 1

-- The rows count where the result has a number for each.
test.eq(0.0, numeric.zeros(0).dot(numeric.zeros(0)))
test.eq('[0.0  0.0  0.0]', numeric.zeros(3, 0).matmul(numeric.zeros(0)).text())
test.eq(3, numeric.zeros(3, 0).sum({axis: 1}).len())

--cytest: pass
