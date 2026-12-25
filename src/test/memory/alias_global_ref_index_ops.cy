-- An index computed with each operator, in an argument that borrows an element of a list behind a global reference: the
-- compiler looks into the operands for a call that could change the global.
use t 'test'

type H:
    xs []str
global g ^H = ^H{xs: {'q%{0}', 'q%{1}', 'q%{2}', 'q%{3}'}}

fn one(s &str) -> str:
    return s.*

i := 1
j := 2
t.eq(one(&g.xs.span()[i % 2]), 'q1')
t.eq(one(&g.xs.span()[i + 1]), 'q2')
t.eq(one(&g.xs.span()[i - 1]), 'q0')
t.eq(one(&g.xs.span()[i * j]), 'q2')
t.eq(one(&g.xs.span()[j / i]), 'q2')
t.eq(one(&g.xs.span()[i && 3]), 'q1')
t.eq(one(&g.xs.span()[i || j]), 'q3')
t.eq(one(&g.xs.span()[i ~ 3]), 'q2')
t.eq(one(&g.xs.span()[i << 1]), 'q2')
t.eq(one(&g.xs.span()[j >> 1]), 'q1')
t.eq(one(&g.xs.span()[-i + 1]), 'q0')
t.eq(one(&g.xs.span()[~i + 3]), 'q1')
t.eq(one(&g.xs.span()[(i + j) % 2]), 'q1')
t.eq(one(&g.xs.span()[if (!(i == 2)) 1 else 0]), 'q1')

-- Raw and narrow integers.
r := r64(1)
s := r64(2)
t.eq(one(&g.xs.span()[int(r + s)]), 'q3')
t.eq(one(&g.xs.span()[int(s - r)]), 'q1')
t.eq(one(&g.xs.span()[int(r * s)]), 'q2')
t.eq(one(&g.xs.span()[int(s / r)]), 'q2')
t.eq(one(&g.xs.span()[int(r % s)]), 'q1')
a := 1.0
b := 2.0
n := i32(1)
m := r32(2)
t.eq(one(&g.xs.span()[int(n)]), 'q1')
t.eq(one(&g.xs.span()[int(m)]), 'q2')

-- An argument that borrows nothing, after a borrow into a list that a global map holds.
global M Map[int, []int] = {}
global F Map[int, []float] = {}
global B Map[int, []bool] = {}
M.get_or_put(1, {}).append(i % 2)
M.get_or_put(1, {}).append(-i)
M.get_or_put(1, {}).append(~i)
M.get_or_put(1, {}).append(int(n))
M.get_or_put(1, {}).append(int(m))
F.get_or_put(1, {}).append(a + b)
F.get_or_put(1, {}).append(a - b)
F.get_or_put(1, {}).append(a * b)
F.get_or_put(1, {}).append(a / b)
F.get_or_put(1, {}).append(a % b)
F.get_or_put(1, {}).append(-a)
F.get_or_put(1, {}).append(float(i))
B.get_or_put(1, {}).append(i < j)
t.eq(M[1].span(), []int{1, -1, -2, 1, 2}.span())
t.eq(F[1].span(), []float{3, -1, 2, 0.5, 1, -1, 1}.span())
t.eq(B[1][0], true)

--cytest: pass