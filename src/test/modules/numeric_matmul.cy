use math
use numeric
use test

a := numeric.matrix({{1, 2, 3}, {4, 5, 6}})
b := numeric.matrix({{1, 0}, {0, 1}, {2, 3}})
test.eq('[ 7.0  11.0]\n[16.0  23.0]', a.matmul(b).text())
test.eq('[14.0  32.0]', a.matmul(a.row(0)).text())
test.eq(32.0, a.row(0).dot(a.row(1)))
test.eq(1.0 * 2.0 + 4.0 * 5.0, a.col(0).dot(a.col(1)))
test.eq(0.0, numeric.zeros(0).dot(numeric.zeros(0)))

-- Views, and a matrix with itself.
test.assert(a.matmul(a.t()).equal(numeric.matrix({{14, 32}, {32, 77}})))
test.assert(a[.., 1..3].matmul(b[1..3, ..]).equal(numeric.matrix({{6, 11}, {12, 23}})))
-- Empty shapes: a sum of nothing is 0.
test.assert(numeric.zeros(2, 0).matmul(numeric.zeros(0, 3)).equal(numeric.zeros(2, 3)))
test.eq(0, numeric.zeros(0, 3).matmul(b).len())
test.assert(numeric.zeros(2, 0).matmul(numeric.zeros(0)).equal(numeric.zeros(2)))
-- A NaN reaches the numbers that it takes part in, also times 0, and no others.
c := numeric.matrix({{math.nan, 0}, {0, 1}})
test.eq('[nan  nan]\n[0.0  1.0]', c.matmul(numeric.matrix({{1, 0}, {0, 1}})).text())

-- Sizes around the blocks: each number is the sum of whole numbers, so it is exact in every order.
for {{1, 1, 1}, {3, 5, 7}, {4, 256, 8}, {97, 257, 9}, {5, 13, 513}} |s|:
    x := numeric.range(0..s[0] * s[1]).map(|v| float(int(v) % 7)).reshape(s[0], s[1])
    y := numeric.range(0..s[1] * s[2]).map(|v| float(int(v) % 5)).reshape(s[1], s[2])
    z := x.matmul(y)
    test.assert(z.equal(y.t().matmul(x.t()).t()))
    for {0, s[2] - 1} |j|:
        test.assert(z.col(j).equal(x.matmul(y.col(j))))
    test.eq(x.row(s[0] - 1).dot(y.col(0)), z[s[0] - 1, 0])

--cytest: pass
